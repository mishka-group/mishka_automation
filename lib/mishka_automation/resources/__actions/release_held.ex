# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.ReleaseHeld do
  @moduledoc """
  `MishkaAutomation.Run`'s `:release_held` (a run ended, `:run_ended`) and `:release_all_held`
  (every five minutes, for each site), and the `:start_waiting` job of a workflow whose starts wait
  for their minute: the held runs of the site that may begin now begin, oldest first, under the
  start lock every fire takes (`Fire.locked/2`). Each starts with `:release`: queued, its time
  limit counted from now, at the level its workflow has now, higher or lower than when it began to
  wait, its job run as the person who started it.

  While Automation is off for the site (`MishkaAutomation.Settings.Switch`) none begins: they wait on,
  and the next pass after it is on again starts them.

  A held run begins while

    * its workflow is on, else it waits;
    * for a trigger's start, its workflow has no connection that is refused (ADR 0020). One of a
      workflow that keeps its starts waiting (ADR 0065) waits for that connection from then on
      (`held_for: :needs`), whatever held it before; a run started by hand begins, as ever;
    * its workflow has a free slot (`max_parallel_runs`) and the site has one ("Runs at once on
      this site", `Fire.site_free_slots/1`);
    * for a trigger's start, its workflow's triggers started fewer than `per_minute` runs in the
      last minute (`MishkaAutomation.Triggers.Waiting`).

  A start that waits its turn while something its steps need is missing (its `needs`,
  `MishkaAutomation.Engine.Needs`, asked in memory) is `held_for: :needs` from then on, and one held so
  is passed over: `MishkaAutomation.Engine.Needs.Wake` lets it wait its turn again.

  Before any of them, the answered runs of a bot that wait their turn (`Run.waits_turn`) go on while
  the bot has a free place, the longest waiting first, with `:go_on`.

  Within a workflow the runs held for a slot come before those held for the minute, each oldest
  first, so a run started by hand never waits behind a flood. Held runs of an archived workflow end
  with its others (`MishkaAutomation.Workflow.Archived`).

  One release reads the workflows with held runs and what each may start (one read, and it ends
  there when none has any), the site's free slots (one), and the oldest held runs of the workflows
  that may start one (one or two each, of no more workflows than the site has free slots), then
  writes each run it starts. One read more when a start that waits its turn needs something. It starts at most 100 under one lock and goes on under the next.

  When what is left waits for its minute, the workflow's `:start_waiting` job is queued for the
  time the next may begin. With `net?: true` (that job, the sweep) it is queued also when this
  release started none, so a lost job is made again.

  ## Telemetry

  `[:mishka_cms, :automation_run, :released]` (`released_event/0`) for each held run that starts,
  with the measurement `:waited_ms` and the metadata `:site_id`, `:workflow_id`, `:run_id` and
  `:held_for` (the limit that held it; `:turn` for an answered run that goes on).
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Ash.Sort

  alias MishkaAutomation.Connection.Skips
  alias MishkaAutomation.Engine.Needs
  alias MishkaAutomation.Engine.Needs.Notice
  alias MishkaAutomation.Resources.Actions.Fire
  alias MishkaAutomation.{Run, Workflow}
  alias MishkaAutomation.Settings.{Defaults, Switch}
  alias MishkaAutomation.Triggers.{Gather, TurnedAway, Waiting}

  @released [:mishka_cms, :automation_run, :released]
  @most 100
  @by_hand Waiting.by_hand()

  @doc "Attach to it to hear a held run start (see the moduledoc)."
  @spec released_event() :: [atom()]
  def released_event, do: @released

  @impl Ash.Resource.Actions.Implementation
  def run(%{action: %{name: :release_held}, tenant: site_id}, _opts, _context)
      when is_binary(site_id),
      do: release(site_id)

  def run(%{action: %{name: :release_all_held}, tenant: site_id}, _opts, _context)
      when is_binary(site_id) do
    :ok = Waiting.sweep(site_id)
    :ok = Gather.wake(site_id)
    release(site_id, net?: true)
  end

  def run(_input, _opts, _context), do: :ok

  @doc """
  Starts the held runs of `site_id` that may begin now (see the moduledoc). `opts`: `:net?`, true
  for a pass that also makes a lost `:start_waiting` job again.
  """
  @spec release(String.t(), keyword()) :: :ok | {:error, term()}
  def release(site_id, opts \\ []),
    do: if(Switch.on?(site_id), do: release_on(site_id, opts), else: :ok)

  defp release_on(site_id, opts) do
    case Fire.locked(%{site_id: site_id}, fn -> pass(site_id, opts) end) do
      {:error, _error} = error ->
        error

      %{count: count, room: room, waits: waits} ->
        # Once committed, so a node that asks again finds the room.
        Enum.each(room, &TurnedAway.room_everywhere/1)
        Enum.each(waits, fn {id, needs} -> Notice.tell(id, site_id, needs, :starts) end)
        if count >= @most, do: release(site_id, opts), else: :ok
    end
  end

  defp pass(site_id, opts) do
    {workflows, waits} = able(site_id)
    workflows = Enum.map(workflows, &turns/1)
    live = Enum.filter(workflows, &(&1.state in [:active, :paused]))
    started = live |> Enum.filter(&begins?/1) |> begin(site_id)

    Enum.each(live, &minute(&1, started[&1.id] || [], opts[:net?]))

    %{
      count: started |> Map.values() |> Enum.sum_by(&length/1),
      room: for(workflow <- live, room?(workflow, started[workflow.id]), do: workflow.id),
      waits: waits
    }
  end

  # The answered runs of a bot that waited their turn go on before anything of it begins, the longest
  # waiting first, also while the bot is paused: they began long ago.
  defp turns(%{turns_waiting: 0} = workflow), do: workflow

  defp turns(workflow) do
    free = slots(workflow)

    gone_on =
      Run
      |> Ash.Query.filter(workflow_id == ^workflow.id and waits_turn)
      |> Ash.Query.sort(turn_since: :asc, id: :asc)
      |> first(free, workflow)
      |> Enum.map_reduce(%{}, fn run, actors ->
        {actor, actors} = actor(run, actors)
        {go_on(run, actor), actors}
      end)
      |> elem(0)

    %{workflow | going_count: workflow.going_count + length(gone_on)}
  end

  defp go_on(run, actor) do
    run
    |> Ash.Changeset.for_update(:go_on, %{}, engine(run, actor))
    |> Ash.update!()

    released(run, run.turn_since, DateTime.utc_now(), :turn)
  end

  # The workflows with held runs, once the starts that something is missing for are set aside, and
  # those of them whose owner is to be told what is missing.
  defp able(site_id) do
    workflows = workflows(site_id)

    refused = Enum.flat_map(workflows, &refused_since/1)
    needing = workflows |> Enum.filter(&(&1.held_with_needs > 0)) |> set_aside(site_id)

    case refused ++ needing do
      [] -> {workflows, []}
      aside -> {workflows(site_id), for({id, needs, true} <- aside, do: {id, needs})}
    end
  end

  # The starts of its triggers that waited their turn when a connection of theirs was refused, while
  # the workflow keeps its starts waiting: two reads, only then.
  defp refused_since(
         %{while_refused: :wait, skipping_connection_id: id, oldest_held_at: %DateTime{}} =
           workflow
       )
       when is_binary(id) do
    also = Skips.needs(%{workflow | waits_for: []})

    starts =
      workflow
      |> held()
      |> Ash.Query.filter(
        started_by_kind not in ^@by_hand and not fragment("? && ?::text[]", needs, ^also)
      )

    with true <- Ash.exists?(starts, tenant: workflow.site_id, authorize?: false),
         missing when missing != %{} <- Needs.missing(also, workflow.site_id) do
      [wait_for(starts, workflow, missing, %{also: also})]
    else
      _none_or_back -> []
    end
  end

  defp refused_since(_workflow), do: []

  defp set_aside([], _site_id), do: []

  defp set_aside(workflows, site_id) do
    by_id = Map.new(workflows, &{&1.id, &1})
    ids = Map.keys(by_id)

    Run
    |> Ash.Query.filter(
      workflow_id in ^ids and state == :held and held_for != :needs and
        fragment("? <> '{}'", needs)
    )
    |> Ash.Query.select([:workflow_id, :needs])
    |> Ash.Query.distinct([:workflow_id, :needs])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.group_by(& &1.workflow_id, & &1.needs)
    |> Enum.flat_map(fn {id, needs} ->
      aside(by_id[id], needs |> List.flatten() |> Needs.missing(site_id))
    end)
  end

  defp aside(_workflow, missing) when missing == %{}, do: []

  defp aside(workflow, missing) do
    needs = Map.keys(missing)
    starts = workflow |> held() |> Ash.Query.filter(fragment("? && ?::text[]", needs, ^needs))
    [wait_for(starts, workflow, missing, %{})]
  end

  defp wait_for(starts, workflow, missing, input) do
    %Ash.BulkResult{status: :success} =
      Ash.bulk_update(starts, :needs_missing, input,
        tenant: workflow.site_id,
        authorize?: false,
        strategy: :atomic,
        return_errors?: true,
        notify?: true
      )

    {workflow.id, Map.keys(missing), Needs.begin(workflow, missing)}
  end

  defp workflows(site_id) do
    Workflow
    |> Ash.Query.filter(exists(runs, state == :held or waits_turn))
    |> Ash.Query.select([
      :id,
      :site_id,
      :state,
      :level,
      :max_parallel_runs,
      :max_run_seconds,
      :skipping_connection_id,
      :while_refused,
      :starts_wait_most,
      :starts_wait_hours,
      :waits_for
    ])
    |> Ash.Query.load([
      :oldest_held_at,
      :held_by_hand,
      :held_for_minute,
      :held_with_needs,
      :waiting_starts,
      :going_count,
      :turns_waiting,
      :started_lately,
      :oldest_started_lately
    ])
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  defp begins?(workflow),
    do:
      workflow.state == :active and slots(workflow) > 0 and
        if(refused?(workflow),
          do: workflow.held_by_hand > 0,
          else: not is_nil(workflow.oldest_held_at)
        )

  defp refused?(workflow), do: not is_nil(workflow.skipping_connection_id)

  defp slots(workflow), do: max(workflow.max_parallel_runs - workflow.going_count, 0)

  defp this_minute(workflow),
    do: max(Waiting.limits(workflow).per_minute - workflow.started_lately, 0)

  # The oldest `free` runs of the site are among the `free` workflows whose own oldest is oldest.
  defp begin([], _site_id), do: %{}

  defp begin(workflows, site_id) do
    free = min(Fire.site_free_slots(site_id), @most)
    by_id = Map.new(workflows, &{&1.id, &1})

    workflows
    |> Enum.sort_by(& &1.oldest_held_at, DateTime)
    |> Enum.take(free)
    |> Enum.flat_map(&next(&1, free))
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.take(free)
    |> Enum.map_reduce(%{}, fn {_place, run}, actors ->
      {actor, actors} = actor(run, actors)
      {start(run, by_id[run.workflow_id], actor), actors}
    end)
    |> elem(0)
    |> Enum.group_by(& &1.workflow_id)
  end

  # The runs of one workflow that may begin, each with its place among the site's: the id of the
  # oldest run from it on, so its own order holds beside another workflow's.
  defp next(workflow, free) do
    most = min(slots(workflow), free)

    workflow
    |> oldest(most, this_minute(workflow))
    |> Enum.reverse()
    |> Enum.map_reduce(nil, fn run, place ->
      place = if is_nil(place), do: run.id, else: min(run.id, place)
      {{place, run}, place}
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  # While a connection is refused only what a person or another workflow started begins.
  defp oldest(%{skipping_connection_id: id} = workflow, most, _starts) when is_binary(id),
    do:
      workflow
      |> held()
      |> Ash.Query.filter(started_by_kind in ^@by_hand)
      |> read(most, workflow)

  defp oldest(workflow, most, starts) when starts >= most,
    do: workflow |> held() |> read(most, workflow)

  # The minute holds some of its triggers' starts back; a run started by hand waits for no minute.
  defp oldest(workflow, most, starts) do
    by_hand = workflow |> held() |> Ash.Query.filter(started_by_kind in ^@by_hand)
    triggers = workflow |> held() |> Ash.Query.filter(started_by_kind not in ^@by_hand)

    (read(by_hand, most, workflow) ++ read(triggers, starts, workflow))
    |> Enum.sort_by(&{&1.held_for == :per_minute, &1.id})
    |> Enum.take(most)
  end

  defp held(workflow),
    do:
      Ash.Query.filter(
        Run,
        workflow_id == ^workflow.id and state == :held and held_for != :needs
      )

  defp read(query, most, workflow) do
    query
    |> Ash.Query.sort([{Ash.Sort.expr_sort(held_for == :per_minute, :boolean), :asc}, id: :asc])
    |> first(most, workflow)
  end

  defp first(_query, 0, _workflow), do: []

  defp first(query, most, workflow),
    do:
      query
      |> Ash.Query.limit(most)
      |> Ash.read!(tenant: workflow.site_id, authorize?: false)

  defp start(run, workflow, actor) do
    begun =
      run
      |> Ash.Changeset.for_update(
        :release,
        %{deadline_at: deadline(workflow), level_at_start: workflow.level},
        engine(run, actor)
      )
      |> Ash.update!()

    released(run, run.inserted_at, begun.started_at, run.held_for)
  end

  defp released(run, since, now, held_for) do
    :telemetry.execute(
      @released,
      %{waited_ms: DateTime.diff(now, since, :millisecond)},
      %{
        site_id: run.site_id,
        workflow_id: run.workflow_id,
        run_id: run.id,
        held_for: held_for
      }
    )

    run
  end

  # What is left of the starts held for the minute, once the minute is used up, waits for the
  # workflow's own job; what is left for a slot begins as a run ends.
  defp minute(%{state: :active, skipping_connection_id: nil} = workflow, started, net?) do
    of_triggers = Enum.count(started, &(&1.started_by_kind not in @by_hand))
    left = workflow.held_for_minute - Enum.count(started, &(&1.held_for == :per_minute))
    used_up? = this_minute(workflow) <= of_triggers

    case left > 0 and ((used_up? and of_triggers > 0) or net? == true) do
      true -> Waiting.queue(workflow, Waiting.next_time(workflow.oldest_started_lately))
      false -> :ok
    end
  end

  defp minute(_workflow, _started, _net?), do: :ok

  defp room?(_workflow, nil), do: false

  defp room?(workflow, _started),
    do: workflow.waiting_starts >= Waiting.limits(workflow).most

  defp actor(%{started_by_id: id}, actors) when is_nil(id) or is_map_key(actors, id),
    do: {actors[id], actors}

  defp actor(%{started_by_id: id}, actors) do
    actor =
      case MishkaAutomation.Engine.Actor.lookup(%{"id" => id}) do
        {:ok, actor} -> actor
        {:error, _gone} -> nil
      end

    {actor, Map.put(actors, id, actor)}
  end

  defp engine(run, actor), do: [tenant: run.site_id, actor: actor, authorize?: false]

  defp deadline(workflow) do
    case Defaults.run_limit(workflow.max_run_seconds, Defaults.get(workflow.site_id)) do
      nil -> nil
      seconds -> DateTime.add(DateTime.utc_now(), seconds, :second)
    end
  end
end
