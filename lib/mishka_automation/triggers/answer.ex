# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.Answer do
  @moduledoc """
  A workflow answers a CMS event inside the action that asks (#146, ADR 0080): before a post is
  published it looks for banned words and says yes, or no with a sentence on the form.

  `MishkaAutomation.Triggers.Taps` calls `ask/5` in the process that fired the event, for a site
  whose listened set holds an answering trigger on it. The workflow runs in memory
  (`MishkaAutomation.Memory`), in another process.

  ## What the action pays, and what can never happen to it

  The action is inside its own database transaction, so:

    * **It runs no query.** It reads the listened set and the settings cache, starts one helper and
      waits. The helper reads what it needs with its own connection, and sees the database as it was
      before the write: the proposed values are in the run's input
      (`MishkaAutomation.Triggers.Answer.Shape`).
    * **It waits on its own clock**, at most the trigger's `timeout_ms`
      (`MishkaAutomation.Settings.Defaults.answer_ms/2`, 800 by default). At the end of it the helper
      is killed, and the run ends at the same moment.
    * **It is linked to nothing**, and one reference is both the monitor of the helper and the
      address of its answer, so an answer that comes late never lands in its mailbox.
    * **It never raises, exits or halts the event's other plugins.** They heard the event before, or
      hear it after, with the same data; a no is one more error on the changeset.

  ## When there is no answer

  A run that was asked and did not answer leaves it to the trigger's `fallback`: `pass` (the default)
  gives the data back as it came, `refuse` stops the action with the trigger's own sentence. That is
  a run that took too long, failed, raised, went past its memory, ended with no "Answer the caller",
  said something the event cannot use or was refused a start, and no place for one more: at most
  `memory.answer_at_once` of the config (8) wait at once on a node, never more than a third of the
  database's connections, since the action and its run may each hold one. Each logs one warning.

  A workflow that is **not there** is not asked, and the data goes back unchanged whatever the
  fallback says: Automation off on the site, the workflow paused or archived, the trigger off, "Only
  when" that does not hold, the site's or the workflow's memory runs off, paused or moved to durable.
  So switching any of them off never stops a site from publishing. Neither is one asked about a
  changeset another plugin already refused. An event "Only when" turns away is counted for the trigger's
  card (`MishkaAutomation.Triggers.TurnedAway`).

  ## Two workflows on one event

  Two answers cannot both go back, so a publish, a switch-on and a resume refuse the second
  (`MishkaAutomation.Triggers.Answering`). When two got in at the same moment the older trigger
  answers (`MishkaAutomation.Triggers.Taps`), and the other's card says so.

  ## Loops

  The run is one level deeper than the write that asked (`MishkaAutomation.Engine.Origin`), and what
  it reads through the site's own API carries that. It writes nothing, so it can start no chain, and
  a write of any workflow is asked about however deep it is.

  ## Telemetry

  `[:mishka_cms, :automation_tap, :answered]` once for each event that was asked, with the
  measurement `:ms` and the metadata `:event`, `:site_id`, `:workflow_id`, `:trigger_id`,
  `:outcome` and `:fallback` (`"pass"`, `"refuse"`, or nil when the answer or nothing decided).
  Outcomes: `:passed`, `:refused`, `:changed`, `:not_there`, and with a fallback `:timeout`, `:full`,
  `:crashed`, `:failed`, `:no_answer`, `:unreadable` or `:not_started`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Memory.{Control, Fire, Gate, Stats, Triggers}
  alias MishkaAutomation.Resources.Actions.Fire, as: DurableFire
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Triggers.Answer.Shape
  alias MishkaAutomation.Triggers.{Events, OnlyWhen, TurnedAway}

  @helpers MishkaAutomation.Triggers.Answer.Helpers
  @answered [:mishka_cms, :automation_tap, :answered]
  @share 3
  @go_ms 5_000

  @typedoc "The answering trigger of an event and a site, as the listened set keeps it."
  @type spec :: %{
          trigger_id: String.t(),
          workflow_id: String.t(),
          since: DateTime.t(),
          answer: MishkaAutomation.Triggers.Events.answer(),
          timeout_ms: pos_integer() | nil,
          fallback: String.t(),
          refusal: String.t() | nil
        }

  @doc "The telemetry event of an event that was asked, see the moduledoc."
  @spec answered_event() :: [atom()]
  def answered_event, do: @answered

  @doc "The children `MishkaAutomation.Application` starts: the helpers' supervisor."
  @spec children() :: [Supervisor.child_spec() | {module(), keyword()}]
  def children, do: [{Task.Supervisor, name: @helpers, max_children: at_once()}]

  @doc """
  How many actions of this node may wait for an answer at once: `memory.answer_at_once` of the
  config, at most a third of the repo's `pool_size`. One warning when the config asks for more.
  """
  @spec at_once() :: pos_integer()
  def at_once do
    asked = Defaults.shipped().memory.answer_at_once

    room =
      :mishka_cms_core |> Application.fetch_env!(:repo) |> pool_size() |> div(@share) |> max(1)

    own = :mishka_automation |> Application.get_env(:memory, []) |> Map.new()

    if is_map_key(own, :answer_at_once) and asked > room do
      Logger.warning(
        "automation: #{asked} actions may not wait for a workflow's answer at once: the database " <>
          "has room for #{room}, a third of its pool_size"
      )
    end

    min(asked, room)
  end

  defp pool_size(repo), do: Keyword.get(repo.config(), :pool_size, 10)

  @doc """
  The spec of an answering `trigger` (its settings say `delivery: "answer"`) whose event is answered
  the way `answer` says.
  """
  @spec spec(map(), MishkaAutomation.Triggers.Events.answer()) :: spec()
  def spec(trigger, answer),
    do: %{
      trigger_id: trigger.id,
      workflow_id: trigger.workflow_id,
      since: trigger.inserted_at,
      answer: answer,
      timeout_ms: trigger.settings["timeout_ms"],
      fallback: trigger.settings["fallback"] || "pass",
      refusal: trigger.settings["refusal"]
    }

  @doc """
  Asks the workflow of `spec` about `event` on `site_id` and answers the event's `data` as it goes
  back (see the moduledoc). Runs in the process that fired the event.
  """
  @spec ask(String.t(), String.t(), spec(), term(), map() | nil) :: term()
  def ask(_event, _site_id, _spec, %Ash.Changeset{valid?: false} = refused, _meta), do: refused

  def ask(event, site_id, spec, data, meta) do
    began = now()
    deadline = began + Defaults.answer_ms(spec.timeout_ms, site_id)
    origin = Origin.of_meta(meta)

    said =
      waited(
        fn ->
          touched = Words.union(Events.touched(event, data, meta), Origin.touched(origin))
          work(spec, site_id, data, {origin, touched}, deadline)
        end,
        deadline
      )

    {outcome, decision, fallback} = decided(said, spec)
    told(event, site_id, spec, outcome, fallback, now() - began)
    if fallback, do: missed(event, site_id, spec, outcome)
    Shape.put(decision, data)
  end

  defp now, do: System.monotonic_time(:millisecond)

  # The helper waits for the reference of its own monitor, which is also where its answer goes.
  defp waited(work, deadline) do
    case start(work) do
      {:ok, pid} ->
        ref = Process.monitor(pid, alias: :reply_demonitor)
        send(pid, {:go, ref})
        await(ref, pid, deadline)

      {:error, :max_children} ->
        :full

      {:error, _reason} ->
        :crashed
    end
  end

  # An exit here (the supervisor is gone) would leave the action through the installer, which
  # passes one on to whoever fired the event.
  defp start(work) do
    Task.Supervisor.start_child(@helpers, fn ->
      receive do
        {:go, ref} -> send(ref, {ref, work.()})
      after
        @go_ms -> :ok
      end
    end)
  catch
    :exit, reason -> {:error, reason}
  end

  defp await(ref, pid, deadline) do
    receive do
      {^ref, said} -> said
      {:DOWN, ^ref, :process, _pid, _reason} -> :crashed
    after
      max(deadline - now(), 0) ->
        Process.demonitor(ref, [:flush])
        Process.exit(pid, :kill)
        late(ref)
    end
  end

  # What came between the end of the wait and the demonitor is taken out of the mailbox.
  defp late(ref) do
    receive do
      {^ref, _said} -> :timeout
    after
      0 -> :timeout
    end
  end

  # In the helper.
  defp work(spec, site_id, data, {origin, touched}, deadline) do
    input = Shape.input(data)

    with {:ok, %{trigger: trigger, workflow: workflow} = entry} <-
           Triggers.entry(spec.trigger_id, site_id),
         :ok <- DurableFire.live(trigger, workflow),
         :on <- memory(site_id, workflow),
         :holds <- only_when(trigger, input) do
      entry
      |> Fire.fire(nil, input,
        wait: true,
        started_by_kind: :event,
        depth: origin && Origin.next_depth(origin),
        touched: touched,
        within: max(deadline - now(), 0)
      )
      |> read(spec, data)
    else
      _not_there -> :not_there
    end
  end

  # An event its "Only when" does not hold for is counted, so its card can say that the event came.
  defp only_when(trigger, input) do
    case OnlyWhen.holds?(trigger.settings["only_when"], input) do
      true -> :holds
      false -> TurnedAway.count(trigger, :unmatched)
    end
  end

  defp memory(site_id, workflow) do
    case Gate.row(site_id).state do
      :off -> :off
      site -> Control.state(site, workflow.memory_state)
    end
  end

  defp read({:answered, :answered, %{answer: said}}, spec, data) do
    case Shape.decide(spec.answer, said, data) do
      {:ok, decision} -> {:said, decision}
      :error -> :unreadable
    end
  end

  defp read({:answered, :ok, _ended}, _spec, _data), do: :no_answer
  defp read({:answered, :timeout, _ended}, _spec, _data), do: :timeout
  defp read({:answered, _outcome, _ended}, _spec, _data), do: :failed
  defp read(_not_started, _spec, _data), do: :not_started

  # Back in the action's process.
  defp decided(:not_there, _spec), do: {:not_there, :pass, nil}
  defp decided({:said, :pass}, _spec), do: {:passed, :pass, nil}
  defp decided({:said, {:refuse, _why, _field} = refuse}, _spec), do: {:refused, refuse, nil}
  defp decided({:said, change}, _spec), do: {:changed, change, nil}

  defp decided(outcome, %{answer: :changeset, fallback: "refuse"} = spec),
    do: {outcome, {:refuse, spec.refusal, nil}, "refuse"}

  defp decided(outcome, _spec), do: {outcome, :pass, "pass"}

  defp told(event, site_id, spec, outcome, fallback, ms),
    do:
      :telemetry.execute(@answered, %{ms: ms}, %{
        event: event,
        site_id: site_id,
        workflow_id: spec.workflow_id,
        trigger_id: spec.trigger_id,
        outcome: outcome,
        fallback: fallback
      })

  # A run that began is counted and kept by the memory runs themselves; one with no place is not.
  # The log says the kind of the failure, never a step's words or values.
  defp missed(event, site_id, spec, outcome) do
    if outcome == :full, do: Stats.refused(spec.workflow_id, site_id)

    Logger.warning(fn ->
      "automation: workflow #{spec.workflow_id} did not answer #{event} on site #{site_id} " <>
        "(#{outcome}), so its fallback did: #{spec.fallback}"
    end)
  end
end
