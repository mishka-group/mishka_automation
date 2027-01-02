# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.Fire do
  @moduledoc """
  The `:fire` and `:send_test` actions of `MishkaAutomation.Trigger`: how a trigger starts a run, the one
  place every kind of trigger goes through (#15): a schedule's tick, a webhook call, a CMS event, a
  named signal, another extension's trigger type. A trigger whose type is not installed any more
  fires as a trigger by hand (`MishkaAutomation.TriggerType.Manual`).

  A message from outside over a limit of its door (`MishkaAutomation.Guard.Limits`, asked first) is `skipped`, and the signal
  says when to come again (`limited/1`); one the limits hold makes a run that waits for a person or the next day
  (`held_for: :guard`), past the checks below but the slots.

  `:fire` (`MishkaAutomation.fire_trigger/3`, the engine's only) checks, in order, and stores the
  incoming event as one `MishkaAutomation.Signal` with what happened:

    1. the trigger is on and not removed, else `skipped`;
    2. Automation is on for the site (`MishkaAutomation.Settings.Switch`), else `skipped`;
    3. the workflow is live (active), else `skipped`;
    4. the event was not caused by a run of this same workflow (`origin`,
       `MishkaAutomation.Engine.Origin`), unless the trigger says `own_changes: "start"`, else
       `skipped` with "This workflow's own change did not start it again." and the hop said once
       (`[:mishka_cms, :automation_trigger, :loop_stopped]`, reason `:same_workflow`);
    5. the run it would start is not deeper in its chain than the site allows
       (`Origin.not_too_deep/3`, a call to the site's own webhook from one of its runs; a CMS
       event's tap refused a deeper one before), else `skipped` with `Origin.too_deep_note/0` and
       the hop said once (reason `:too_deep`);
    6. the same event id did not start (or queue) a run within the site's hours (`dedupe_hours`,
       when the trigger keeps `dedupe`, or always when the event comes `once`, from a signal
       step's outbox), else `repeated`;
    7. the workflow's triggers started it fewer than the site's `per_minute` times in the last
       minute, and none of their starts waits for its minute, else the run waits for its own
       (`held` for `:per_minute`, `MishkaAutomation.Triggers.Waiting`). A start that would wait,
       for its minute or for a slot, while as many of the workflow's triggers' starts wait as may,
       is turned away: no run and no signal is stored, it is counted
       (`MishkaAutomation.Triggers.TurnedAway`), and the signal handed back, never stored, says
       `turned_away`;
    8. someone to run as: the workflow's owner, else the person who made it, else `failed`
       (`runs_as/1`);
    9. nothing the start surely needs is missing (#348, `MishkaAutomation.Engine.Needs`), such as a tool
       that is off: else the run waits (`held` for `:needs`), within the same limits, until it is back.
       The caller of a trigger that answers with the run's output (`respond: "output"`) would wait for
       nothing, so its start is `skipped` with the reason, and the webhook says at once that the workflow
       can't run now (`cannot_run?/1`);
    10. the workflow does not skip its runs while a connection is refused (its
       `skipping_connection_id`, ADR 0020, `MishkaAutomation.Connection.Skips`), else the start
       is kept as a run in the state `skipped`, already ended, whose error and the signal's note
       name the connection, and the signal is `skipped`. Such a run holds no slot and can be run
       again from its page.

  Every fire that passes is its own run, isolated from the others. The workflow runs at most
  `max_parallel_runs` at once, and its site at most its "Runs at once on this site"
  (`MishkaAutomation.Settings.Defaults.at_once/1`), each counting runs queued, running or
  waiting, sandbox runs aside: a fire over either, or while older held runs of the workflow wait,
  makes its run `held` and the signal `queued`, and the run keeps which limit held it
  (`held_for`: `:workflow` or `:site`, `hold/2`); the oldest held runs of the site start when a
  run ends (`MishkaAutomation.Resources.Actions.ReleaseHeld`). A start over the workflow's starts
  a minute is held the same way (`held_for: :per_minute`), and the first of them queues the job
  that lets them begin. A waiting run keeps the version that was live when its event came. The checks, the start and the
  signal run in one Ash transaction holding a Postgres advisory lock on the site (`locked/2`,
  `pg_advisory_xact_lock`, released as it ends), which the release takes too, so two events
  arriving at the same instant count the slots one after the other.

  Then it starts the run with `MishkaAutomation.start_run` only, as that person, with what the
  trigger's type says started it (`started_by/0`), the trigger's title and its `start_key`, so the
  run begins at that start's entry and walks its line (a row added on the Triggers tab starts the
  main one); the run's own checks
  (`MishkaAutomation.Engine.BeforeStart`: the site switch, plugins such as a budget, the CMS
  permission the workflow asks of that person) and the
  workflow's input shape still hold, and their sentence is the signal's note (`failed`). A start
  refused so (a live version that no longer builds among them) does not roll back the fire's
  transaction (`rollback_on_error?: false`), so the failed signal is kept and the event's job ends
  well, with no error for each event heard. A live version that no longer builds is said once: the
  first failed signal is kept and the owner told, the rest are counted
  (`MishkaAutomation.Workflow.Unreadable`).

  A fire that starts nothing (`repeated`, `skipped`) is kept as a signal at most so many times a
  minute for a trigger (`TurnedAway.logs?/1`); the rest are counted, and the signal handed back is
  not stored.

  A run starts as the workflow's owner because a trigger never acts with more than a person of the
  project may: the owner's roles and permissions hold for every step, as for a run started by
  hand.

  `:send_test` (`MishkaAutomation.send_trigger_test/2`, through `send_test/2`) sends a test of the
  trigger as the action's actor: a sandbox run of its workflow (a draft's included), as that
  person, stored as a `test` signal. It checks only the site's switch, and never moves the
  trigger's last time.

  ## Telemetry

    * `[:mishka_cms, :automation_trigger, :fired]` (`fired_event/0`) after every signal is stored,
      a refused webhook call's included (`MishkaAutomation.Resources.Changes.StoreSignal`), with
      the metadata `:site_id`, `:trigger_id`, `:workflow_id`, `:source` and `:outcome`.
    * `[:mishka_cms, :automation_run, :held]` (`held_event/0`) when a fire's run is held, with the
      metadata `:site_id`, `:workflow_id`, `:run_id`, `:trigger_id` and `:held_for` (`:workflow`,
      `:site`, `:per_minute`, `:needs` or `:guard`).
    * `[:mishka_cms, :automation_trigger, :unmatched]` (`unmatched_event/0`) when a CMS event or a
      named signal reached no trigger (none listens, or none's "Only when" held,
      `MishkaAutomation.Resources.Actions.SignalTriggers`), with the measurement `:listening` (how
      many listen on it) and the metadata `:site_id`, `:kind` (`"event"` or `"signal"`), `:name`
      and `:event_id`; a `Logger.debug` line says the same. It stores no signal: every CMS write
      would otherwise fill the site's log.
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext
  import Ash.Expr, only: [expr: 1]
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Connection.Skips
  alias MishkaAutomation.Engine.{Lines, Needs, Origin}
  alias MishkaAutomation.Guard.{Held, Limits, Trusted, Words}
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.{Plugins, Run, Signal}
  alias MishkaAutomation.Settings.{Defaults, Switch}
  alias MishkaAutomation.Triggers.Defaults, as: TriggerDefaults
  alias MishkaAutomation.Triggers.{Gather, TurnedAway, Waiting}
  alias MishkaAutomation.Workflow.Unreadable

  @engine %{private: %{ash_oban?: true}}
  @fired [:mishka_cms, :automation_trigger, :fired]
  @unmatched [:mishka_cms, :automation_trigger, :unmatched]
  @held [:mishka_cms, :automation_run, :held]
  @going [:queued, :running, :waiting]
  @busy [:queued, :running]
  @by_hand Waiting.by_hand()
  @lock_space 0x4D41_7472

  @doc "Attach to it to hear every signal stored, with its outcome (see the moduledoc)."
  @spec fired_event() :: [atom()]
  def fired_event, do: @fired

  @doc "Attach to it to hear a CMS event or a named signal that no trigger took (see the moduledoc)."
  @spec unmatched_event() :: [atom()]
  def unmatched_event, do: @unmatched

  @doc "Attach to it to hear a fire's run held for a free slot (see the moduledoc)."
  @spec held_event() :: [atom()]
  def held_event, do: @held

  @impl Ash.Resource.Actions.Implementation
  def run(%{action: %{name: :fire}, arguments: %{trigger: trigger} = given}, _opts, _context) do
    case Limits.asked(trigger, given) do
      :ok -> fire(trigger, given, nil)
      {:held, held} -> trigger |> fire(given, held) |> held_told(trigger, held)
      {:limited, said, seconds} -> limited(trigger, said, seconds, given)
    end
  end

  # Once the start is kept, so the card names one that waits.
  defp held_told({:ok, %{outcome: :queued}} = answer, trigger, %{said: said}) do
    :ok = Held.told(trigger, said)
    answer
  end

  defp held_told(answer, _trigger, _held), do: answer

  defp limited(trigger, said, seconds, given) do
    with {:ok, signal} <- unstarted(trigger, :skipped, said, given),
         do: {:ok, Ash.Resource.put_metadata(signal, :limited, seconds)}
  end

  @doc "In how many seconds the sender may come again, when the signal a fire handed back is of a message over a limit; else nil."
  @spec limited(Signal.t()) :: pos_integer() | nil
  def limited(signal), do: signal.__metadata__[:limited]

  defp fire(trigger, given, held) do
    module = type(trigger.type)
    workflow = workflow(trigger)
    source = given[:source] || module.info().source

    workflow
    |> locked(fn ->
      result =
        with :ok <- live(trigger, workflow),
             :ok <- Origin.not_own(trigger, workflow.id, Origin.from(given[:origin])),
             :ok <- Origin.not_too_deep(trigger, workflow.id, Origin.from(given[:origin])),
             :ok <- not_repeated(trigger, given[:event_id], given[:once]),
             {:ok, turn} <- turn(workflow, trigger, held),
             {:ok, actor} <- runs_as(workflow) do
          start(workflow, trigger, module, actor, Map.merge(given, turn))
        end

      {outcome, note, run} = said(result)

      store(trigger, workflow, source, outcome, note, run, given)
    end)
    |> unreadable_told(workflow)
  end

  # Its owner hears it once the signal is kept, from the one fire that marked the workflow.
  defp unreadable_told({:ok, %{note: note} = signal} = answer, workflow) do
    if signal.__metadata__[:unreadable] == true, do: Unreadable.tell(workflow, note)
    answer
  end

  defp unreadable_told(answer, _workflow), do: answer

  @doc """
  Sends a test of `trigger` as `actor`: a sandbox run of its workflow, stored as a `test` signal
  (`MishkaAutomation.Trigger`'s `:send_test`, which has already checked that `actor` may).
  """
  @spec send_test(MishkaAutomation.Trigger.t(), map()) :: {:ok, Signal.t()} | {:error, term()}
  def send_test(trigger, actor) do
    module = type(trigger.type)
    workflow = workflow(trigger)

    given = %{
      source: "test",
      sandbox: true,
      actor: actor,
      event_id: nil,
      payload: tested(trigger)
    }

    result =
      case Switch.on?(trigger.site_id) do
        true -> start(workflow, trigger, module, actor, given)
        false -> {:skipped, gettext("Automation is switched off on this site.")}
      end

    {outcome, note, run} = said(result)

    store(trigger, workflow, "test", outcome, note, run, given)
  end

  # What a test hands its run: a run of a trigger that gathers holds a list.
  defp tested(trigger) do
    case Gather.gathers?(trigger) do
      true -> %{"items" => [%{"test" => true}]}
      false -> %{"test" => true}
    end
  end

  @doc """
  Whether the events `trigger` gathered (`MishkaAutomation.Triggers.Gather`) may start a run now:
  `{:ok, workflow}`; `{:stays, workflow}` while the workflow is paused or skips its runs; `:off`
  while Automation is off for the site; `{:ended, sentence}` when the trigger or its workflow
  starts nothing any more. The workflow holds its live version.
  """
  @spec standing(map()) :: {:ok | :stays, map()} | :off | {:ended, String.t()}
  def standing(trigger) do
    case Switch.on?(trigger.site_id) do
      true -> standing_on(trigger)
      false -> :off
    end
  end

  defp standing_on(%{on: false}),
    do: ended(gettext_noop("The trigger was switched off before it started."))

  defp standing_on(%{removed_at: at}) when not is_nil(at),
    do: ended(gettext_noop("The trigger was removed before it started."))

  defp standing_on(trigger) do
    trigger
    |> workflow()
    |> Ash.load!(:live_version, authorize?: false)
    |> case do
      %{state: :active, skipping_connection_id: nil} = workflow -> {:ok, workflow}
      %{state: state} = workflow when state in [:active, :paused] -> {:stays, workflow}
      _gone -> ended(gettext_noop("The workflow stopped being live before it started."))
    end
  end

  defp ended(text), do: {:ended, plain("default", text, [])}

  @doc """
  Starts one run with the oldest events `trigger` gathered (`MishkaAutomation.Triggers.Gather`),
  through the gates of a fire and under the same lock; the events are the run's in the same
  transaction, and one signal is stored for all. `asked`: `:least` and `:most` events, and
  `:give_up`, a sentence, when the run is to be kept as cancelled with it (`:before`: only events
  heard before then).

  Answers `:none` when fewer than `:least` wait, `{outcome, count}` with how many events are in the
  run, or `:stays` when no run could start and they wait on.
  """
  @spec gather(map(), map()) :: :none | :stays | {atom(), pos_integer()}
  def gather(trigger, asked) do
    workflow = workflow(trigger)

    locked(workflow, fn ->
      with [_ | _] = events <- Gather.oldest(trigger, asked),
           {:ok, turn} <- gathered_turn(workflow, trigger, asked) do
        gathered(trigger, workflow, events, Map.merge(asked, turn))
      else
        [] -> :none
        _full -> :stays
      end
    end)
    |> told(trigger)
  end

  # Told once the transaction is over, so whoever hears it reads the run.
  defp told({outcome, events, run}, trigger) do
    :ok = Gather.told(events, trigger, run, outcome)
    {outcome, length(events)}
  end

  defp told({:error, error}, _trigger), do: raise(Ash.Error.to_error_class(error))
  defp told(nothing, _trigger), do: nothing

  defp gathered_turn(_workflow, _trigger, %{give_up: reason}) when is_binary(reason),
    do: {:ok, %{hold: {:workflow, :behind}}}

  defp gathered_turn(workflow, trigger, _asked) do
    with {:ok, %{skipped: _note}} <- turn(workflow, trigger, nil), do: :stays
  end

  defp gathered(trigger, workflow, events, asked) do
    module = type(trigger.type)
    count = length(events)

    given = %{
      source: module.info().source,
      payload: %{"items" => Enum.map(events, & &1.payload)},
      touched: Enum.reduce(events, [], &Words.union(&2, &1.touched)),
      depth: events |> Enum.map(& &1.depth) |> Enum.max(),
      label: "#{trigger.title} · #{Gather.held(count)}",
      hold: asked.hold,
      begins_at: asked[:begins_at],
      given_up: is_binary(asked[:give_up]),
      gathered: count
    }

    started =
      case runs_as(workflow) do
        {:ok, actor} -> start(workflow, trigger, module, actor, given)
        {:failed, _note} = failed -> failed
      end

    kept = %{given | payload: %{"events" => count}}

    case {started, asked[:give_up]} do
      {{outcome, note}, nil} when outcome in [:failed, :unreadable] ->
        {:ok, signal} = store(trigger, workflow, given.source, outcome, note, nil, kept)
        unreadable_told({:ok, signal}, workflow)
        :stays

      {started, nil} ->
        {outcome, note, run} = said(started)
        in_run(trigger, workflow, events, {outcome, note, run}, kept)

      {started, reason} ->
        run = given_up(started, reason)

        in_run(
          trigger,
          workflow,
          events,
          {:skipped, "#{Gather.held(count)}: #{reason}", run},
          kept
        )
    end
  end

  # A start that is refused even so (nobody to run as, a version that no longer builds) leaves its
  # signal alone.
  defp given_up({:queued, _note, run}, reason) do
    run =
      run
      |> Ash.Changeset.for_update(:too_old, %{reason: reason},
        tenant: run.site_id,
        authorize?: false
      )
      |> Ash.update!()

    :ok = Lines.run_cancelled(run)
    run
  end

  defp given_up(_refused, _reason), do: nil

  defp in_run(trigger, workflow, events, {outcome, note, run}, kept) do
    :ok = Gather.settle(events, run && run.id, trigger.site_id)
    {:ok, _signal} = store(trigger, workflow, kept.source, outcome, note, run, kept)
    {outcome, events, run}
  end

  @doc """
  An event of `trigger` that starts nothing before any fire: a signal with `outcome` and `note`, or
  one more in the count (`MishkaAutomation.Triggers.TurnedAway.logs?/1`).
  """
  @spec unstarted(map(), :skipped | :repeated, String.t(), map()) ::
          {:ok, Signal.t()} | {:error, term()}
  def unstarted(trigger, outcome, note, given) do
    source = given[:source] || type(trigger.type).info().source
    store(trigger, %{id: trigger.workflow_id}, source, outcome, note, nil, given)
  end

  @doc "Why an event that came before starts nothing."
  @spec repeated_note() :: String.t()
  def repeated_note, do: gettext("The same event arrived before, so it started nothing.")

  @doc """
  Runs `fun` in one Ash transaction holding the start lock of the site of `workflow` (anything
  with a `site_id`; a Postgres advisory lock, released as the transaction ends): every fire and
  every release of held runs of one site counts its slots under it, the workflow's and the
  site's. Answers what `fun` answers, or the transaction's error.
  """
  @spec locked(map(), (-> term())) :: term()
  def locked(workflow, fun) do
    [Run, Signal]
    |> Ash.transact(fn ->
      lock!(workflow)
      fun.()
    end)
    |> case do
      {:ok, stored} -> stored
      {:error, _error} = error -> error
    end
  end

  @doc """
  Takes the start lock of the site of `workflow` inside the transaction already open (a run's
  `:start` started by hand); it is released as that transaction ends.
  """
  @spec lock!(map()) :: :ok
  def lock!(%{site_id: site_id}) do
    repo = AshPostgres.DataLayer.Info.repo(Run, :mutate)
    repo.query!("SELECT pg_advisory_xact_lock($1, $2)", [@lock_space, lock_key(site_id)])
    :ok
  end

  defp lock_key(site_id), do: :erlang.phash2(site_id, 2_147_483_647)

  @doc "The module of the start type `key`; a start of a type that is gone is a start by hand."
  @spec type(String.t()) :: module()
  def type(key) do
    case Plugins.fetch(:trigger_types, key) do
      {:ok, module} -> module
      :error -> MishkaAutomation.TriggerType.Manual
    end
  end

  defp workflow(trigger) do
    MishkaAutomation.Workflow
    |> Ash.get!(trigger.workflow_id,
      tenant: trigger.site_id,
      authorize?: false,
      load: [:owner, :live_needs]
    )
  end

  @doc """
  `:ok` when `trigger` may start `workflow` now: the trigger is on and not removed, Automation is
  on for its site and the workflow is live; else `{:skipped, why}`, the sentence a person reads.
  """
  @spec live(map(), map()) :: :ok | {:skipped, String.t()}
  def live(%{on: false}, _workflow), do: {:skipped, gettext("The trigger is off.")}

  def live(%{removed_at: at}, _workflow) when not is_nil(at),
    do: {:skipped, gettext("The trigger was removed.")}

  def live(trigger, workflow) do
    cond do
      not Switch.on?(trigger.site_id) ->
        {:skipped, gettext("Automation is switched off on this site.")}

      workflow.state != :active ->
        {:skipped, gettext("The workflow is not live, so it starts nothing.")}

      true ->
        :ok
    end
  end

  defp not_repeated(%{dedupe: false}, _event_id, once) when once != true, do: :ok
  defp not_repeated(_trigger, nil, _once), do: :ok

  defp not_repeated(trigger, event_id, _once) do
    since =
      DateTime.add(
        DateTime.utc_now(),
        -TriggerDefaults.get("dedupe_hours", trigger.site_id),
        :hour
      )

    Signal
    |> Ash.Query.filter(
      trigger_id == ^trigger.id and event_id == ^event_id and outcome in [:started, :queued] and
        inserted_at >= ^since
    )
    |> Ash.exists?(tenant: trigger.site_id, authorize?: false)
    |> case do
      true -> {:repeated, repeated_note()}
      false -> :ok
    end
  end

  # Whether a trigger's start begins now, waits its turn, is kept as a `skipped` run, or is turned
  # away. A workflow that skips its runs while a connection is refused (ADR 0020) counts no slot; one
  # that keeps them waiting needs the connection as it needs a tool (ADR 0065).
  # Two reads (three with none, one more for the site's slots). What it needs is read with the
  # workflow and asked in memory.
  # One a limit on words from outside holds (`MishkaAutomation.Guard.Limits`) waits beside the queue.
  defp turn(_workflow, _trigger, %{} = held),
    do: {:ok, %{hold: {:guard, :behind}, guard: held}}

  defp turn(workflow, trigger, nil) do
    needs = Needs.of_workflow(workflow, trigger.start_key) ++ Skips.needs(workflow)
    missing = Needs.missing(needs, workflow.site_id)

    case missing != %{} and answers?(trigger) do
      true -> {:cannot_run, Needs.refused_note(missing)}
      false -> queued(workflow, needs, missing)
    end
  end

  defp queued(workflow, needs, missing) do
    limits = Waiting.limits(workflow)
    lately = started_lately(workflow)

    case {lately.count < limits.per_minute, workflow} do
      {true, %{skipping_connection_id: id, while_refused: :skip}} when is_binary(id) ->
        {:ok, %{skipped: Skips.note(workflow)}}

      {room?, _starts_or_waits} ->
        waiting = waiting(workflow, needs)

        workflow
        |> hold(waiting, missing, room? and waiting.minute == 0)
        |> kept(waiting, limits, lately)
    end
  end

  # Whether whoever made the event waits for the run's answer.
  defp answers?(%{settings: %{"respond" => "output"}}), do: true
  defp answers?(_trigger), do: false

  @doc """
  Whether the signal a fire handed back says that the start was refused since something it needs is
  missing and its caller waits for an answer.
  """
  @spec cannot_run?(Signal.t()) :: boolean()
  def cannot_run?(signal), do: signal.__metadata__[:cannot_run] == true

  defp kept(nil, _waiting, _limits, _lately), do: {:ok, %{hold: nil}}

  defp kept(_hold, %{starts: starts}, %{most: most}, _lately) when starts >= most,
    do: {:turned_away, Waiting.turned_away_note(most)}

  defp kept({:per_minute, _spell} = hold, %{minute: 0}, _limits, lately),
    do: {:ok, %{hold: hold, begins_at: Waiting.next_time(lately.oldest)}}

  defp kept(hold, _waiting, _limits, _lately), do: {:ok, %{hold: hold}}

  defp started_lately(workflow) do
    since = DateTime.add(DateTime.utc_now(), -60, :second)

    Run
    |> Ash.Query.filter(
      workflow_id == ^workflow.id and started_at > ^since and started_by_kind not in ^@by_hand
    )
    |> Ash.aggregate!([{:count, :count}, {:oldest, :min, field: :started_at}],
      tenant: workflow.site_id,
      authorize?: false
    )
  end

  # The held runs of the workflow: all that wait for no need and those of them started by hand, those
  # of its triggers, those held for their minute, and those held for exactly what this start needs.
  defp waiting(workflow, needs) do
    held = Ash.Query.filter(Run, workflow_id == ^workflow.id and state == :held)

    Ash.aggregate!(
      held,
      [
        {:all, :count, query: [filter: expr(held_for not in [:needs, :guard])]},
        {:by_hand, :count,
         query: [
           filter: expr(held_for not in [:needs, :guard] and started_by_kind in ^@by_hand)
         ]},
        {:starts, :count,
         query: [filter: expr(held_for != :guard and started_by_kind not in ^@by_hand)]},
        {:minute, :count, query: [filter: expr(held_for == :per_minute)]},
        {:same, :count,
         query: [
           filter: expr(held_for == :needs and fragment("? = ?::text[]", needs, ^needs))
         ]}
      ],
      tenant: workflow.site_id,
      authorize?: false
    )
  end

  @doc """
  How many more runs `workflow` may start now: its `max_parallel_runs` less its runs going
  (queued, running or waiting, sandbox runs aside), never below 0. Ask it under `locked/2`.
  """
  @spec free_slots(map()) :: non_neg_integer()
  def free_slots(workflow) do
    going =
      Run
      |> Ash.Query.filter(workflow_id == ^workflow.id and sandbox == false and state in ^@going)
      |> Ash.count!(tenant: workflow.site_id, authorize?: false)

    max(workflow.max_parallel_runs - going, 0)
  end

  @doc """
  How many more runs the site `site_id` may start now: its "Runs at once on this site"
  (`MishkaAutomation.Settings.Defaults.at_once/1`) less its runs queued or running, sandbox runs
  aside, never below 0. A run that waits holds no job, so it frees its place (a card may wait a
  day); its workflow's own limit (`free_slots/1`) still counts it. Ask it under `locked/2`.
  """
  @spec site_free_slots(String.t()) :: non_neg_integer()
  def site_free_slots(site_id) do
    going =
      Run
      |> Ash.Query.filter(sandbox == false and state in ^@busy)
      |> Ash.count!(tenant: site_id, authorize?: false)

    max(Defaults.at_once(site_id) - going, 0)
  end

  @doc """
  Whether a new run of `workflow` from the start `key` that no trigger starts (a person's, another
  workflow's step's) waits its turn, for which limit, and where in its workflow's
  held spell: `{:needs, :behind}` while something the start needs is missing
  (`MishkaAutomation.Engine.Needs`), or older ones that needed it have not gone on yet; `{:workflow, :behind}` when older runs of it already wait, `{:workflow, :first}`
  when it has no free slot (`free_slots/1`), `{:site, :first}` when its site has none
  (`site_free_slots/1`), nil when it starts now. `:first` is the run that opens a held spell
  (none of the workflow's runs waits yet), the one its owner is told about
  (`MishkaAutomation.Resources.Notifiers.TellOwner`). The starts of its triggers that wait for
  their minute hold it back in nothing, nor do any of them while a connection is refused, since they
  don't begin then (ADR 0020). Ask it under the start lock. Three reads.
  """
  @spec hold(map(), String.t() | nil) :: {:workflow | :site | :needs, :first | :behind} | nil
  def hold(workflow, key \\ nil) do
    needs = Needs.of_workflow(workflow, key)
    waiting = waiting(workflow, needs)

    before =
      if is_nil(workflow.skipping_connection_id),
        do: waiting.all - waiting.minute,
        else: waiting.by_hand

    hold(
      workflow,
      %{waiting | all: before},
      Needs.missing(needs, workflow.site_id),
      true
    )
  end

  # Whoever writes the run says whether it is the first that waits for it
  # (`MishkaAutomation.Resources.Changes.StartRun`).
  defp hold(_workflow, %{same: same}, missing, _minute?) when missing != %{} or same > 0,
    do: {:needs, :behind}

  defp hold(_workflow, waiting, _missing, false = _minute?) do
    spell = if waiting.all > 0, do: :behind, else: :first
    {:per_minute, spell}
  end

  defp hold(workflow, waiting, _missing, true) do
    cond do
      waiting.all > 0 -> {:workflow, :behind}
      free_slots(workflow) == 0 -> {:workflow, :first}
      site_free_slots(workflow.site_id) == 0 -> {:site, :first}
      true -> nil
    end
  end

  @doc """
  The person a run of `workflow` nobody starts by hand acts as: its owner, with their permissions,
  else who made it; `{:failed, sentence}` when there is none.
  """
  @spec runs_as(map()) :: {:ok, map()} | {:failed, String.t()}
  def runs_as(%{owner_id: id}) when is_binary(id), do: person(id)
  def runs_as(%{created_by_id: id}) when is_binary(id), do: person(id)

  def runs_as(_workflow),
    do: {:failed, gettext("This workflow has no owner to run as.")}

  defp person(id) do
    case MishkaAutomation.Engine.Actor.lookup(%{"id" => id}) do
      {:ok, %{} = user} -> {:ok, user}
      _gone -> {:failed, gettext("The person it runs as is gone.")}
    end
  end

  defp start(workflow, trigger, module, actor, given) do
    payload = given[:payload] || %{}

    touched =
      Words.of_start(
        module,
        trigger.type,
        trigger.settings,
        payload,
        Words.carried(given),
        Trusted.name(trigger)
      )

    %{workflow_id: workflow.id, input: payload, sandbox: given[:sandbox] == true}
    |> MishkaAutomation.start_run(
      actor: given[:actor] || actor,
      tenant: workflow.site_id,
      rollback_on_error?: false,
      context: %{
        automation_trigger: %{
          started_by: started_by(module, given),
          label: given[:label] || trigger.title,
          start_key: trigger.start_key,
          hold: given[:hold],
          skipped: given[:skipped],
          given_up: given[:given_up],
          gathered: given[:gathered],
          signal_depth: given[:depth],
          touched: touched,
          trigger_id: if(given[:sandbox] != true, do: trigger.id),
          guard: given[:guard]
        }
      }
    )
    |> case do
      {:ok, run} -> begun(run, trigger, workflow, given)
      {:error, error} -> {refused(error), sentence(error)}
    end
  end

  defp refused(error), do: if(Unreadable.error?(error), do: :unreadable, else: :failed)

  defp begun(run, trigger, workflow, given) do
    :ok = Unreadable.clear(workflow)

    case run do
      %{state: :held} -> held(run, trigger, workflow, given[:begins_at])
      %{state: :skipped} -> {:skipped, run.error, run}
      _started -> {:started, nil, run}
    end
  end

  defp held(run, trigger, workflow, begins_at) do
    if begins_at, do: Waiting.queue(workflow, begins_at)

    :telemetry.execute(@held, %{}, %{
      site_id: run.site_id,
      workflow_id: run.workflow_id,
      run_id: run.id,
      trigger_id: trigger.id,
      held_for: run.held_for
    })

    {:queued, held_note(run), run}
  end

  @doc "Why a held run waits, in one sentence, by its `held_for`."
  @spec held_note(map()) :: String.t()
  def held_note(%{held_for: :site, site_id: site_id}),
    do:
      plain(
        "default",
        gettext_noop(
          "The site runs at most {$count} at once (Settings, Limits); this run waits its turn."
        ),
        count: Defaults.at_once(site_id)
      )

  def held_note(%{held_for: :per_minute, site_id: site_id}),
    do: "per_minute" |> TriggerDefaults.get(site_id) |> Waiting.held_note()

  def held_note(%{held_for: :guard, held_why: "" <> why}), do: why

  def held_note(%{held_for: :needs, needs: needs, site_id: site_id}),
    do: needs |> Needs.missing(site_id) |> Needs.note()

  def held_note(_run),
    do: gettext("The workflow runs as many as it may at once; this run waits its turn.")

  defp started_by(_module, %{sandbox: true}), do: :person
  defp started_by(module, _given), do: module.info().started_by

  defp sentence(%{errors: [_ | _] = errors}), do: Enum.map_join(errors, " ", &worded/1)
  defp sentence(error) when is_exception(error), do: worded(error)
  defp sentence(_error), do: gettext("The run could not start.")

  defp worded(%{message: message}) when is_binary(message), do: message
  defp worded(error), do: Raised.sentence(error, "the start of a run")

  defp said({outcome, _note, _run} = said) when outcome in [:started, :queued, :skipped],
    do: said

  defp said({outcome, note}), do: {outcome, note, nil}

  defp store(trigger, workflow, source, :cannot_run, note, run, given) do
    with {:ok, signal} <- store(trigger, workflow, source, :skipped, note, run, given),
         do: {:ok, Ash.Resource.put_metadata(signal, :cannot_run, true)}
  end

  # Turned away: nothing is stored, and this node remembers that the workflow is full.
  defp store(trigger, workflow, source, :turned_away, note, _run, _given) do
    :ok = TurnedAway.count(trigger, :turned_away)
    :ok = TurnedAway.full(workflow.id)
    {:ok, unstored(trigger, source, :turned_away, note)}
  end

  # The first is kept and marks the workflow; the others say nothing new, so they are counted. A test
  # is a person's, who reads the answer.
  defp store(trigger, workflow, source, :unreadable, note, run, given) do
    case given[:sandbox] == true or Unreadable.mark(workflow, note) do
      true ->
        with {:ok, signal} <- stored(trigger, workflow, source, :failed, note, run, given),
             do: {:ok, Ash.Resource.put_metadata(signal, :unreadable, given[:sandbox] != true)}

      false ->
        :ok = TurnedAway.count(trigger, :unlogged)
        {:ok, unstored(trigger, source, :failed, note)}
    end
  end

  defp store(trigger, workflow, source, outcome, note, run, given) do
    if outcome in [:started, :queued], do: TurnedAway.room(workflow.id)

    case is_struct(run) or outcome not in [:repeated, :skipped] or
           TurnedAway.logs?(trigger) do
      true -> stored(trigger, workflow, source, outcome, note, run, given)
      false -> {:ok, unstored(trigger, source, outcome, note)}
    end
  end

  defp unstored(trigger, source, outcome, note),
    do: %Signal{
      site_id: trigger.site_id,
      trigger_id: trigger.id,
      workflow_id: trigger.workflow_id,
      source: source,
      kind: trigger.type,
      outcome: outcome,
      note: note
    }

  defp stored(trigger, workflow, source, outcome, note, run, given) do
    attributes = %{
      source: source,
      kind: trigger.type,
      event_id: given[:event_id],
      outcome: outcome,
      note: note && String.slice(note, 0, 500),
      payload: given[:payload] || %{},
      sandbox: given[:sandbox] == true,
      trigger_id: trigger.id,
      trigger_title: trigger.title,
      workflow_id: workflow.id,
      run_id: run && run.id
    }

    Signal
    |> Ash.Changeset.for_create(:store, attributes, tenant: trigger.site_id, context: @engine)
    |> Ash.create()
  end
end
