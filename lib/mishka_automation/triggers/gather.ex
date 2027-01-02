# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule MishkaAutomation.Triggers.Gather do
  @moduledoc """
  "Gather events" (#344): a trigger that starts one run over many events, not a run for each. An
  import that saves 5,000 products makes 5 runs of 1,000, each with the products under
  `input.items`, which a "For each" group works through.

  It is an option of the event and the webhook trigger (`gather` in their settings), off until a
  person picks it, with two limits (`plan/1`): `gather_most`, how many events a run holds at most
  (1,000), and `gather_seconds`, how long the first of them waits for others (10).

  ## Hearing an event

  `hear/2` writes one small row (`MishkaAutomation.GatheredEvent`) and nothing else: no job, no
  lock, no signal, no run. Two things a row would need a query for are kept in this node's memory:

    * **Whether there is room.** A trigger holds at most ten times the site's "Starts that may
      wait" (50,000), and a large event takes more of it. A node asks the database how much is left,
      and then hears its own share of that (what is left, over the number of servers) before it asks
      again. Past the limit an event is turned away and counted, and a webhook's caller hears 429
      (`MishkaAutomation.Triggers.TurnedAway`).
    * **Whether its job is queued.** Each trigger has one (`:gather` of `MishkaAutomation.Trigger`),
      and a node that knows of one queues none until that one's time has come.

  ## The job

  `drain/2` takes the oldest rows, up to a run's most, and starts one run with them under the start
  lock (`MishkaAutomation.Resources.Actions.Fire.gather/2`), through every gate a fire has: the
  workflow's starts a minute count it as one. The rows are the run's in the same transaction, so a
  server that stops in between has started nothing and lost nothing. It goes on while a full batch
  waits; what is left waits for others until the seconds are over. A node that heard a full batch
  brings the job forward, so nobody waits for the seconds.

  After a job that found something one more comes, a last look, `gather_seconds` later: another
  node may still believe in the job that came early. A last look that finds nothing is the end, and
  no job exists while nothing is heard.

  ## What does not start

    * The workflow is paused, skips its runs while a connection is refused, or Automation is off:
      the events wait, and go on when it does (`wake/2`).
    * The run's start was refused, or as many starts wait as may: the events wait, and the job
      comes again in some minutes.
    * An event waited longer than "A start waits at most": it goes into a run that is cancelled
      with that sentence, so a person can start it by hand, and is counted
      (`MishkaAutomation.Triggers.Waiting.lost/2`).
    * The trigger was switched off or removed, or the workflow archived: the same, with that
      sentence, uncounted.

  A workflow whose runs run in memory (ADR 0017) starts a gathered run as a durable one.

  ## Telemetry

    * `[:mishka_cms, :automation_trigger, :gathered]` (`gathered_event/0`) for each run started
      with gathered events, with the measurements `:count` and `:waited_ms` (of the oldest) and the
      metadata `:site_id`, `:workflow_id`, `:trigger_id`, `:run_id` and `:outcome`.
    * `[:mishka_cms, :automation_trigger, :drained]` (`drained_event/0`) as a trigger's job ends,
      with the measurement `:runs` and the metadata `:trigger_id` and `:site_id`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Engine.{Branches, Origin}
  alias MishkaAutomation.{GatheredEvent, Topics, Trigger}
  alias MishkaAutomation.Guard.{Limits, Words}
  alias MishkaAutomation.Resources.Actions.Fire
  alias MishkaAutomation.Triggers.{Defaults, TurnedAway, Waiting}
  alias MishkaCmsCore.Localized

  @table __MODULE__
  @engine %{private: %{ash_oban?: true}}
  @gathered [:mishka_cms, :automation_trigger, :gathered]
  @drained [:mishka_cms, :automation_trigger, :drained]
  @types ["event", "webhook"]
  @most 1_000
  @seconds 10
  @path "input.items"
  @times 10
  @weighed 10_240
  @run_bytes 10_485_760
  @runs_a_job 50
  @full_ms 1_000
  @again_seconds 120

  @type plan :: %{most: pos_integer(), seconds: pos_integer()}

  @doc "The telemetry event of a run started with gathered events, see the moduledoc."
  @spec gathered_event() :: [atom()]
  def gathered_event, do: @gathered

  @doc "The telemetry event of a trigger's job that ended, see the moduledoc."
  @spec drained_event() :: [atom()]
  def drained_event, do: @drained

  @doc "Where a gathered run holds its events, as a step reads it."
  @spec path() :: String.t()
  def path, do: @path

  @doc """
  Makes this node's table; its owner is `MishkaAutomation.Triggers.TurnedAway`. It is made for many
  readers: once a trigger's inbox is full a call only reads it, and one that writes it writes a
  database row too.
  """
  @spec table() :: :ok
  def table do
    :ets.new(@table, [
      :named_table,
      :public,
      :set,
      write_concurrency: true,
      read_concurrency: true
    ])

    :ok
  end

  @doc "Whether `trigger` (a row, or one of a draft) gathers what it hears."
  @spec gathers?(map()) :: boolean()
  def gathers?(%{type: type, settings: settings}) when type in @types and is_map(settings),
    do: setting(settings, :gather) == true

  def gathers?(_trigger), do: false

  @doc "How many events a run of a trigger with these `settings` holds at most, and how long the first waits."
  @spec plan(map()) :: plan()
  def plan(settings),
    do: %{
      most: setting(settings, :gather_most) || @most,
      seconds: setting(settings, :gather_seconds) || @seconds
    }

  defp setting(settings, key), do: Map.get(settings, key) || Map.get(settings, to_string(key))

  ## Hearing

  @doc """
  One event or call of `trigger`: `given` holds its `:event_id`, `:payload`, `:depth` and
  `:origin`. Answers `:gathered`, `:repeated`, `{:turned_away | :skipped, sentence}`, or `{:limited, sentence, seconds}` for a
  message from outside over a limit of its door (`MishkaAutomation.Guard.Limits`).
  """
  @spec hear(Trigger.t(), map()) ::
          :gathered
          | :repeated
          | {:turned_away | :skipped, String.t()}
          | {:limited, String.t(), pos_integer()}
  def hear(trigger, given) do
    origin = Origin.from(given[:origin])

    # Only a trigger of a live workflow hears anything.
    with :ok <- Fire.live(trigger, %{state: :active}),
         :ok <- Origin.not_own(trigger, trigger.workflow_id, origin),
         :ok <- Origin.not_too_deep(trigger, trigger.workflow_id, origin),
         :ok <- room(trigger),
         :ok <- Limits.asked(trigger, Map.put(given, :waits, false)) do
      trigger |> put(given) |> heard(trigger, given)
    else
      {:skipped, note} ->
        unstarted(trigger, :skipped, note, given)

      {:turned_away, _note} = turned_away ->
        turned_away

      {:limited, note, _seconds} = limited ->
        with {:skipped, _} <- unstarted(trigger, :skipped, note, given), do: limited
    end
  end

  defp put(trigger, given) do
    payload = given[:payload] || %{}
    bytes = payload |> JSON.encode_to_iodata!() |> IO.iodata_length()
    hours = Defaults.get("dedupe_hours", trigger.site_id)

    GatheredEvent
    |> Ash.Changeset.for_create(
      :hear,
      %{
        trigger_id: trigger.id,
        workflow_id: trigger.workflow_id,
        key: if(trigger.dedupe, do: given[:event_id]),
        payload: payload,
        bytes: bytes,
        weight: 1 + div(bytes, @weighed),
        depth: given[:depth] || 0,
        touched: Words.carried(given),
        forgotten_before: DateTime.add(DateTime.utc_now(), -hours, :hour)
      },
      tenant: trigger.site_id,
      context: @engine
    )
    |> Ash.create!(return_skipped_upsert?: true)
  end

  defp heard(%{__metadata__: %{upsert_skipped: true}}, trigger, given),
    do: unstarted(trigger, :repeated, Fire.repeated_note(), given)

  defp heard(event, trigger, _given) do
    :ets.update_counter(
      @table,
      {:room, trigger.id},
      {2, -event.weight},
      {{:room, trigger.id}, 0, 0}
    )

    soon(trigger)
    :gathered
  end

  defp unstarted(trigger, outcome, note, given) do
    {:ok, _signal} = Fire.unstarted(trigger, outcome, note, given)
    if outcome == :repeated, do: :repeated, else: {outcome, note}
  end

  # Whether the inbox has room, by this node's share of what was left when it last asked.
  defp room(trigger) do
    case :ets.lookup(@table, {:room, trigger.id}) do
      [{_key, left, _until}] when left > 0 -> :ok
      [{_key, _left, until}] -> if until > now(), do: turned_away(trigger), else: ask(trigger)
      [] -> ask(trigger)
    end
  end

  defp ask(trigger) do
    left = limit(trigger.site_id) - weighed(trigger)

    case left > 0 do
      true ->
        share = max(div(left, length(Node.list()) + 1), 1)
        :ets.insert(@table, {{:room, trigger.id}, share, 0})
        :ok

      false ->
        :ets.insert(@table, {{:room, trigger.id}, 0, now() + @full_ms})
        turned_away(trigger)
    end
  end

  defp turned_away(trigger) do
    :ok = TurnedAway.count(trigger, :turned_away)
    {:turned_away, turned_away_note(limit(trigger.site_id))}
  end

  @doc "How many events a trigger of the site holds at most: ten times its \"Starts that may wait\"."
  @spec limit(String.t()) :: pos_integer()
  def limit(site_id), do: @times * Defaults.get("starts_wait_most", site_id)

  @doc "Why an event was turned away, in one sentence."
  @spec turned_away_note(pos_integer()) :: String.t()
  def turned_away_note(limit),
    do:
      plain(
        "default",
        gettext_noop("Turned away: as many events wait to be gathered as may, {$count}."),
        count: Localized.number(limit)
      )

  defp weighed(trigger),
    do:
      trigger
      |> waiting()
      |> Ash.sum!(:weight, tenant: trigger.site_id, authorize?: false, default: 0)

  defp waiting(trigger),
    do: Ash.Query.filter(GatheredEvent, trigger_id == ^trigger.id and is_nil(gathered_at))

  ## The job

  @doc "The uniqueness of a trigger's `:gather` job: one that has not begun."
  @spec one_job() :: keyword()
  def one_job, do: Waiting.one_job()

  # A node queues a job when it knows of none to come, and brings it forward once it has heard a
  # full batch since.
  defp soon(trigger) do
    plan = plan(trigger.settings)
    key = {:job, trigger.id}

    case :ets.lookup(@table, key) do
      [{^key, at, _heard}] ->
        if at > System.system_time(:millisecond),
          do: forward(trigger, plan, :ets.update_counter(@table, key, {3, 1})),
          else: queue_known(trigger, plan)

      [] ->
        queue_known(trigger, plan)
    end
  end

  defp queue_known(trigger, plan) do
    job = queue(trigger, plan.seconds)
    :ets.insert(@table, {{:job, trigger.id}, DateTime.to_unix(job.scheduled_at, :millisecond), 1})
    tell_page(trigger)
    forward(trigger, plan, 1)
  end

  # An open Triggers tab reads what waits again, once for each job and not for each event.
  defp tell_page(%{workflow_id: id}) do
    for topic <- Topics.triggers(id) do
      Phoenix.PubSub.broadcast(MishkaCmsCore.PubSub, topic, %Phoenix.Socket.Broadcast{
        topic: topic,
        event: "gathering",
        payload: %{}
      })
    end
  end

  # Another job follows the one that comes early (a last look at the least), no sooner than the
  # time this node remembers.
  defp forward(trigger, %{most: most, seconds: seconds}, most) do
    at = System.system_time(:millisecond) + seconds * 1_000
    :ets.insert(@table, {{:job, trigger.id}, at, 0})
    queue(trigger, 0, replace: [scheduled: [:scheduled_at]])
    :ok
  end

  defp forward(_trigger, _plan, _heard), do: :ok

  defp queue(trigger, seconds, opts \\ []) do
    AshOban.run_trigger(
      trigger,
      :gather,
      [
        tenant: trigger.site_id,
        scheduled_at: DateTime.add(DateTime.utc_now(), seconds, :second)
      ] ++ opts
    )
  end

  @doc """
  The trigger's job: every run that may start now is started, and the next job queued when one is
  needed. `last_look?` is a job that only looks whether something came late. Answers how many started.
  """
  @spec drain(Trigger.t(), boolean()) :: {:ok, non_neg_integer()}
  def drain(trigger, last_look?) do
    {runs, next} =
      case Fire.standing(trigger) do
        :off ->
          {0, :none}

        {:ended, reason} ->
          give_up(trigger, reason, nil)
          {0, :none}

        {:stays, workflow} ->
          too_old(trigger, workflow)
          {0, :none}

        {:ok, workflow} ->
          too_old(trigger, workflow)
          start(trigger, workflow, 1, 0)
      end

    :ets.delete(@table, {:room, trigger.id})
    follow(trigger, next, last_look? and runs == 0)

    :telemetry.execute(@drained, %{runs: runs}, %{
      trigger_id: trigger.id,
      site_id: trigger.site_id
    })

    {:ok, runs}
  end

  # What a full batch leaves waits for others; one that was refused comes again later.
  defp follow(_trigger, :none, _over?), do: :ok
  defp follow(trigger, :again, _over?), do: queue(trigger, @again_seconds)
  defp follow(trigger, :at_once, _over?), do: queue(trigger, 0)
  defp follow(_trigger, :look, true), do: :ok

  defp follow(trigger, :look, false),
    do: queue(trigger, plan(trigger.settings).seconds, action_arguments: %{last_look: true})

  defp start(_trigger, _workflow, _least, @runs_a_job), do: {@runs_a_job, :at_once}

  defp start(trigger, workflow, least, runs) do
    most = most(trigger.settings, workflow.live_version.definition, trigger.site_id)

    case Fire.gather(trigger, %{least: min(least, most), most: most}) do
      :none -> {runs, :look}
      :stays -> {runs, :again}
      {_outcome, _count} -> start(trigger, workflow, most, runs + 1)
    end
  end

  @doc """
  How many events a run of the workflow whose `definition` is given (as data) takes from a trigger
  with these `settings`: its own "at most", never over what the run can go through. Each For each
  over the events has its items limit, and its steps count towards the workflow's own `max_steps`,
  when it has one, once for each event.
  """
  @spec most(map(), map() | nil, String.t() | nil) :: pos_integer()
  def most(settings, definition, site_id) do
    %{most: most} = plan(settings)

    case loops(definition) do
      [] -> most
      loops -> loops |> bounds(definition, site_id) |> Enum.min() |> min(most) |> max(1)
    end
  end

  # The joins of the groups that go through the events.
  defp loops(%{"steps" => steps}) do
    for %{"type" => "for_each", "group" => group, "settings" => %{"items" => @path}} <- steps,
        %{"type" => "join", "group" => ^group} = join <- steps,
        do: join
  end

  defp loops(_definition), do: []

  defp bounds(loops, %{"steps" => steps} = definition, site_id) do
    limits = definition["limits"] || %{}
    groups = Enum.map(loops, & &1["group"])

    items = Enum.map(loops, &Branches.most_items(&1, %{max_items: limits["max_items"]}, site_id))

    case limits["max_steps"] do
      nil -> items
      max -> [Branches.within_step_runs(steps, groups, max) | items]
    end
  end

  @doc """
  The oldest `most` events that wait for `trigger`, none unless `least` do, and only those heard
  before `before` when given. Asked under the start lock.
  """
  @spec oldest(Trigger.t(), map()) :: [GatheredEvent.t()]
  def oldest(trigger, %{least: least, most: most} = asked) do
    query = trigger |> waiting() |> before(asked[:before])

    case least <= 1 or enough?(query, least, trigger.site_id) do
      false ->
        []

      true ->
        query
        |> Ash.Query.sort(heard_at: :asc, id: :asc)
        |> Ash.Query.limit(most)
        |> Ash.read!(tenant: trigger.site_id, authorize?: false)
        |> light(0)
    end
  end

  defp before(query, nil), do: query
  defp before(query, at), do: Ash.Query.filter(query, heard_at < ^at)

  # A run is full by how many events it holds, or by their size.
  defp enough?(query, least, site_id) do
    held =
      Ash.aggregate!(query, [{:count, :count}, {:bytes, :sum, field: :bytes}],
        tenant: site_id,
        authorize?: false
      )

    held.count >= least or (held.bytes || 0) > @run_bytes
  end

  # As many as fit a run's input (10 MB), one at the least.
  defp light([event | rest], 0), do: [event | light(rest, event.bytes)]

  defp light([%{bytes: bytes} = event | rest], sum) when sum + bytes <= @run_bytes,
    do: [event | light(rest, sum + bytes)]

  defp light(_rest, _sum), do: []

  @doc "The `events` are in the run `run_id`: those with a key keep it alone, the others are deleted."
  @spec settle([GatheredEvent.t()], String.t() | nil, String.t()) :: :ok
  def settle(events, run_id, site_id) do
    {keyed, unkeyed} = Enum.split_with(events, & &1.key)

    %Ash.BulkResult{status: :success} =
      keyed |> named() |> Ash.bulk_update(:gathered, %{run_id: run_id}, bulk(site_id))

    %Ash.BulkResult{status: :success} =
      unkeyed |> named() |> Ash.bulk_destroy(:forget, %{}, bulk(site_id))

    :ok
  end

  defp named(events) do
    ids = Enum.map(events, & &1.id)
    Ash.Query.filter(GatheredEvent, id in ^ids)
  end

  defp bulk(site_id),
    do: [tenant: site_id, authorize?: false, strategy: :atomic, return_errors?: true]

  @doc "Tells that a run was started with `events` (the telemetry event `gathered_event/0`)."
  @spec told([GatheredEvent.t()], Trigger.t(), map() | nil, atom()) :: :ok
  def told([oldest | _rest] = events, trigger, run, outcome) do
    :telemetry.execute(
      @gathered,
      %{
        count: length(events),
        waited_ms: DateTime.diff(DateTime.utc_now(), oldest.heard_at, :millisecond)
      },
      %{
        site_id: trigger.site_id,
        workflow_id: trigger.workflow_id,
        trigger_id: trigger.id,
        run_id: run && run.id,
        outcome: outcome
      }
    )
  end

  ## What starts nothing

  defp too_old(trigger, workflow) do
    %{hours: hours} = Waiting.limits(workflow)
    before = DateTime.add(DateTime.utc_now(), -hours, :hour)

    case give_up(trigger, Waiting.too_old_reason(hours), before) do
      0 -> :ok
      count -> Waiting.lost(trigger, count)
    end
  end

  # Each batch is a cancelled run with its events, so a person can start it by hand. Answers how
  # many events there were.
  defp give_up(trigger, reason, before, events \\ 0) do
    asked = %{least: 1, most: plan(trigger.settings).most, before: before, give_up: reason}

    case Fire.gather(trigger, asked) do
      :none ->
        events

      {_outcome, count} ->
        give_up(trigger, reason, before, events + count)
    end
  end

  @doc """
  The net under the jobs, and the way on after a pause: a job for each trigger of the site (of the
  workflow `workflow_id` when given) whose events wait.
  """
  @spec wake(String.t(), String.t() | nil) :: :ok
  def wake(site_id, workflow_id \\ nil) do
    Trigger
    |> Ash.Query.filter(exists(gathered_events, is_nil(gathered_at)))
    |> of_workflow(workflow_id)
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.each(&queue(&1, 0))
  end

  defp of_workflow(query, nil), do: query
  defp of_workflow(query, id), do: Ash.Query.filter(query, workflow_id == ^id)

  @doc "What a gathered run is called beside its trigger's title: how many events it holds."
  @spec held(non_neg_integer()) :: String.t()
  def held(count),
    do:
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{1 event}}\n* {{{$count} events}}"
        ),
        count: count
      )

  defp now, do: System.monotonic_time(:millisecond)
end
