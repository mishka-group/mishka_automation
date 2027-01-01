# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.SignalTriggers do
  @moduledoc """
  The `:signal` action of `MishkaAutomation.Trigger`: something a trigger may listen on arrived on
  the action's site, a named signal (#15, "A signal", `signal/4`) or a CMS event
  (`type: "event"`, `MishkaAutomation.Triggers.Events.heard/3`). Every trigger of the site that
  listens on `name` (`:listening`), and whose "Only when" holds for `payload`
  (`MishkaAutomation.Triggers.OnlyWhen`), gets a `:hear` job with `event_id` and `payload`, and so
  fires (`MishkaAutomation.Resources.Actions.Fire`). It answers how many triggers were queued; the
  cost when no trigger listens is one indexed read, and no site reads nothing.

  A "Send a signal" step (`MishkaAutomation.StepType.Signal`) reads which triggers listen with
  `listening/4` and queues nothing itself: its effect is a row of the outbox
  (`MishkaAutomation.Effect`), whose delivery queues their `:hear` jobs once with `hear/3`, with
  the step's key as the event id and `once`, so each trigger starts its workflow once for it
  whatever its own `dedupe`. Its `depth` is kept by each started run as its `signal_depth`.
  A CMS event a run caused sends that run's `origin` (`MishkaAutomation.Engine.Origin`) and one
  more than its depth, so events and signals count one chain.

  A CMS event heard by a trigger of a memory workflow (ADR 0017) gets no job: it starts a memory
  run at once, in the caller's process, from the node's cache of the trigger and its workflow
  (`MishkaAutomation.Memory.Fire`), and writes nothing. A CMS event's listening triggers are kept
  by the node (`MishkaAutomation.Memory.Triggers.listening/3`), so on a warm node an event starts
  its memory runs with no read at all. A run a full limit refused is dropped and counted, or queued as a durable one when the
  workflow says `on_full: "spill"`.

  A trigger that gathers events gets no job either: the event is one row of its inbox
  (`MishkaAutomation.Triggers.Gather`).

  A trigger of a workflow with as many starts waiting as may gets no job: the event is turned away
  and counted (`MishkaAutomation.Triggers.TurnedAway`), and nobody else is told, as an event has no
  caller to answer.

  A named signal also wakes the bots that name it (`MishkaAutomation.Bots.Signals`), one more read; a CMS event wakes none.

  When neither a trigger nor a bot took it, it emits `MishkaAutomation.Resources.Actions.Fire.unmatched_event/0`
  and a `Logger.debug` line, and stores no signal.
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query

  require Logger

  alias MishkaAutomation.Bots.Signals
  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Memory.Fire, as: MemoryFire
  alias MishkaAutomation.Memory.Triggers, as: MemoryTriggers
  alias MishkaAutomation.Resources.Actions.Fire
  alias MishkaAutomation.Trigger
  alias MishkaAutomation.Triggers.{Gather, OnlyWhen, TurnedAway}

  @engine %{private: %{ash_oban?: true}}

  @doc """
  Sends the named signal `name` on `site_id`: every trigger of the site that listens on it gets a
  `:hear` job with `payload` and `event_id` (`opts`), and so starts its workflow, and every bot that wakes on it gets it
  in its mailbox. Answers how many triggers and bots heard it. An `:origin` (`MishkaAutomation.Engine.Origin`) makes
  what it starts the next in that run's chain. `:words` says whose words `payload` holds (`:ours`, `:outside` or
  `{:outside, writer}`, `MishkaAutomation.Guard.Words`); a bot takes one that says nothing as from outside.
  """
  @spec signal(String.t(), String.t(), map(), keyword()) :: non_neg_integer()
  def signal(site_id, name, payload \\ %{}, opts \\ []) do
    origin = Origin.from(opts[:origin])

    MishkaAutomation.signal_triggers!(
      name,
      %{
        payload: payload,
        event_id: opts[:event_id],
        depth: opts[:depth] || (origin && Origin.next_depth(origin)),
        origin: origin,
        outside: opts[:words] != :ours,
        touched: Words.handed(opts[:words], "signal")
      },
      tenant: site_id,
      context: @engine
    )
  end

  @doc """
  The triggers of `site_id` that would hear the named signal `name` with `payload` (they listen on
  it and their "Only when" holds), queueing nothing, for a step that says which ones will. `opts`:
  `:event_id`, and `:bots`, the bots that hear it too.
  """
  @spec listening(String.t(), String.t(), map(), keyword()) :: [Trigger.t()]
  def listening(site_id, name, payload, opts),
    do:
      listening(site_id, %{
        type: "signal",
        name: name,
        payload: payload,
        event_id: opts[:event_id],
        bots: opts[:bots]
      })
      |> elem(0)

  @doc """
  Queues the `:hear` job of each trigger of `site_id` in `trigger_ids` that still listens, with
  `arguments` (`:event_id`, `:payload`, `:depth`, `:once`, `:origin`, `:touched`). One read; answers how many
  were queued.
  """
  @spec hear(String.t(), [String.t()], map()) :: non_neg_integer()
  def hear(site_id, trigger_ids, arguments) do
    Trigger
    |> Ash.Query.for_read(:engine_read)
    |> Ash.Query.filter(id in ^trigger_ids and on == true and is_nil(removed_at))
    |> Ash.read!(tenant: site_id, context: @engine)
    |> queue(arguments)
    |> length()
  end

  @impl Ash.Resource.Actions.Implementation
  def run(%{arguments: arguments}, _opts, %{tenant: site_id}) do
    bots = bots(arguments, site_id)
    {matching, unmatched} = listening(site_id, Map.put(arguments, :bots, bots))
    Enum.each(unmatched, &TurnedAway.count(&1, :unmatched))
    {gathering, others} = Enum.split_with(matching, &Gather.gathers?/1)

    {memory, durable} =
      Enum.split_with(others, &memory?(&1, site_id, arguments[:type]))

    Enum.each(gathering, &Gather.hear(&1, arguments))

    Enum.each(memory, &in_memory(&1, site_id, arguments))
    triggers = length(gathering) + length(memory) + (durable |> queue(arguments) |> length())
    {:ok, triggers + Signals.wake(site_id, bots, arguments)}
  end

  defp bots(%{type: "signal", name: name}, site_id) when is_binary(site_id),
    do: Signals.listening(site_id, name)

  defp bots(_event, _site_id), do: []

  # A CMS event of a memory workflow starts a memory run from the node's cache and writes nothing
  # (`MishkaAutomation.Memory.Fire`); a named signal never starts one (Audit `memory_trigger`).
  defp memory?(trigger, site_id, "event") do
    case MemoryTriggers.entry(trigger.id, site_id) do
      {:ok, %{workflow: %{live_mode: :memory}}} -> true
      _durable -> false
    end
  end

  defp memory?(_trigger, _site_id, _type), do: false

  defp in_memory(trigger, site_id, arguments) do
    {:ok, entry} = MemoryTriggers.entry(trigger.id, site_id)

    fired =
      MemoryFire.fire(entry, arguments[:event_id], arguments[:payload] || %{},
        started_by_kind: :event,
        origin: arguments[:origin],
        touched: arguments[:touched],
        depth: arguments[:depth]
      )

    case fired do
      :spill -> queue([trigger], arguments)
      _fired -> :ok
    end
  end

  # Those whose "Only when" holds, and those it does not.
  defp listening(nil, _arguments), do: {[], []}

  defp listening(site_id, %{type: type, name: name, payload: payload} = arguments) do
    listening = listening_of(site_id, type, name)

    listening
    |> Enum.split_with(&OnlyWhen.holds?(&1.settings["only_when"], payload))
    |> unmatched(length(listening), %{
      site_id: site_id,
      kind: type,
      name: name,
      event_id: arguments[:event_id],
      bots: length(arguments[:bots] || [])
    })
  end

  # A CMS event's listening triggers are kept by the node (`MishkaAutomation.Memory.Triggers`), so
  # a warm node starts an event's runs with no read; a named signal reads them each time.
  defp listening_of(site_id, "event", name),
    do: MemoryTriggers.listening(site_id, name, fn -> read_listening(site_id, "event", name) end)

  defp listening_of(site_id, type, name), do: read_listening(site_id, type, name)

  defp read_listening(site_id, type, name) do
    Trigger
    |> Ash.Query.for_read(:listening, %{type: type, name: name})
    |> Ash.read!(tenant: site_id, context: @engine)
  end

  defp queue(triggers, arguments) do
    {full, room} = Enum.split_with(triggers, &TurnedAway.full?(&1.workflow_id))
    Enum.each(full, &TurnedAway.count(&1, :turned_away))

    action_arguments =
      arguments
      |> Map.take([:event_id, :payload, :depth, :once, :origin, :touched])
      |> Map.reject(fn {_name, value} -> value in [nil, []] end)

    Enum.each(room, &AshOban.run_trigger(&1, :hear, action_arguments: action_arguments))
    room
  end

  defp unmatched({[], _not_held} = none, listening, %{bots: 0} = meta) do
    meta = Map.delete(meta, :bots)
    :telemetry.execute(Fire.unmatched_event(), %{listening: listening}, meta)

    Logger.debug(fn ->
      "automation: #{meta.kind} #{meta.name} on site #{meta.site_id} matched no trigger " <>
        "(#{listening} listening, none whose condition held)"
    end)

    none
  end

  defp unmatched(heard, _listening, _meta), do: heard
end
