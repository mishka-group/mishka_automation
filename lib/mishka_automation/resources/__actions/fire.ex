# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.Fire do
  @moduledoc """
  The `:fire` and `:send_test` actions of `MishkaAutomation.Trigger`: how a trigger starts a run, the one
  place every kind of trigger goes through (#15): a schedule's tick, a webhook call, a CMS event, a
  named signal, another extension's trigger type. A trigger whose type is not installed any more
  fires as a trigger by hand (`MishkaAutomation.TriggerType.Manual`).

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
    7. the workflow was not started more than the site's `per_minute` times by its triggers in
       the last minute, else `skipped`;
    8. someone to run as: the workflow's owner, else the person who made it, else `failed`
       (`runs_as/1`);
    9. the workflow does not skip its runs while a connection is refused (its
       `skipping_connection_id`, ADR 0020, `MishkaAutomation.Connection.Skips`), else the start
       is kept as a run in the state `skipped`, already ended, whose error and the signal's note
       name the connection, and the signal is `skipped`. Such a run holds no slot and can be run
       again from its page.

  Every fire that passes is its own run, isolated from the others. The workflow runs at most
  `max_parallel_runs` at once, and its site at most its "Runs at once on this site"
  (`MishkaAutomation.Settings.Defaults.at_once/1`), each counting runs queued, running or
  waiting, sandbox runs aside: a fire over either, or while older held runs of the workflow wait,
  makes its run `held` and the signal `queued`, and the run keeps which limit held it
  (`held_for`: `:workflow` or `:site`, `hold/1`); the oldest held runs of the site start when a
  run ends (`MishkaAutomation.Resources.Actions.ReleaseHeld`). The checks, the start and the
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
  well, with no error for each event heard.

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
      metadata `:site_id`, `:workflow_id`, `:run_id`, `:trigger_id` and `:held_for` (`:workflow`
      or `:site`).
    * `[:mishka_cms, :automation_trigger, :unmatched]` (`unmatched_event/0`) when a CMS event or a
      named signal reached no trigger (none listens, or none's "Only when" held,
      `MishkaAutomation.Resources.Actions.SignalTriggers`), with the measurement `:listening` (how
      many listen on it) and the metadata `:site_id`, `:kind` (`"event"` or `"signal"`), `:name`
      and `:event_id`; a `Logger.debug` line says the same. It stores no signal: every CMS write
      would otherwise fill the site's log.
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Connection.Skips
  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.{Plugins, Run, Signal}
  alias MishkaAutomation.Settings.{Defaults, Switch}
  alias MishkaAutomation.Triggers.Defaults, as: TriggerDefaults

  @engine %{private: %{ash_oban?: true}}
  @fired [:mishka_cms, :automation_trigger, :fired]
  @unmatched [:mishka_cms, :automation_trigger, :unmatched]
  @held [:mishka_cms, :automation_run, :held]
  @going [:queued, :running, :waiting]
  @busy [:queued, :running]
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
    module = type_or_manual(trigger.type)
    workflow = workflow(trigger)
    source = given[:source] || module.info().source

    locked(workflow, fn ->
      result =
        with :ok <- live(trigger, workflow),
             :ok <- Origin.not_own(trigger, workflow.id, Origin.from(given[:origin])),
             :ok <- Origin.not_too_deep(trigger, workflow.id, Origin.from(given[:origin])),
             :ok <- not_repeated(trigger, given[:event_id], given[:once]),
             :ok <- not_too_often(workflow),
             {:ok, actor} <- runs_as(workflow) do
          start(workflow, trigger, module, actor, turn(given, workflow))
        end

      {outcome, note, run} = said(result)

      store(trigger, workflow, source, outcome, note, run, given)
    end)
  end

  @doc """
  Sends a test of `trigger` as `actor`: a sandbox run of its workflow, stored as a `test` signal
  (`MishkaAutomation.Trigger`'s `:send_test`, which has already checked that `actor` may).
  """
  @spec send_test(MishkaAutomation.Trigger.t(), map()) :: {:ok, Signal.t()} | {:error, term()}
  def send_test(trigger, actor) do
    module = type_or_manual(trigger.type)
    workflow = workflow(trigger)

    given = %{
      source: "test",
      sandbox: true,
      actor: actor,
      event_id: nil,
      payload: %{"test" => true}
    }

    result =
      case Switch.on?(trigger.site_id) do
        true -> start(workflow, trigger, module, actor, given)
        false -> {:skipped, gettext("Automation is switched off on this site.")}
      end

    {outcome, note, run} = said(result)

    store(trigger, workflow, "test", outcome, note, run, given)
  end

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

  defp type_or_manual(key) do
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
      load: [:owner]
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
      true -> {:repeated, gettext("The same event arrived before, so it started nothing.")}
      false -> :ok
    end
  end

  defp not_too_often(workflow) do
    limit = TriggerDefaults.get("per_minute", workflow.site_id)
    since = DateTime.add(DateTime.utc_now(), -60, :second)

    count =
      Run
      |> Ash.Query.filter(
        workflow_id == ^workflow.id and started_by_kind != :person and inserted_at >= ^since
      )
      |> Ash.count!(tenant: workflow.site_id, authorize?: false)

    case count >= limit do
      true ->
        {:skipped,
         plain("default", gettext_noop("Over {$count} starts a minute; it waits for the next."),
           count: limit
         )}

      false ->
        :ok
    end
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
  Whether a new run of `workflow` waits its turn, for which limit, and where in its workflow's
  held spell: `{:workflow, :behind}` when older runs of it already wait, `{:workflow, :first}`
  when it has no free slot (`free_slots/1`), `{:site, :first}` when its site has none
  (`site_free_slots/1`), nil when it starts now. `:first` is the run that opens a held spell
  (none of the workflow's runs waits yet), the one its owner is told about
  (`MishkaAutomation.Resources.Notifiers.TellOwner`). Ask it under the start lock. Three reads.
  """
  @spec hold(map()) :: {:workflow | :site, :first | :behind} | nil
  def hold(workflow) do
    held? =
      Run
      |> Ash.Query.filter(workflow_id == ^workflow.id and state == :held)
      |> Ash.exists?(tenant: workflow.site_id, authorize?: false)

    cond do
      held? -> {:workflow, :behind}
      free_slots(workflow) == 0 -> {:workflow, :first}
      site_free_slots(workflow.site_id) == 0 -> {:site, :first}
      true -> nil
    end
  end

  # A workflow that skips its runs while a connection is refused keeps its start as a `skipped`
  # run (ADR 0020), read from the workflow already read: no slot is counted for it.
  defp turn(given, %{skipping_connection_id: nil} = workflow),
    do: Map.put(given, :hold, hold(workflow))

  defp turn(given, workflow), do: Map.put(given, :skipped, Skips.note(workflow))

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

    %{workflow_id: workflow.id, input: payload, sandbox: given[:sandbox] == true}
    |> MishkaAutomation.start_run(
      actor: given[:actor] || actor,
      tenant: workflow.site_id,
      rollback_on_error?: false,
      context: %{
        automation_trigger: %{
          started_by: started_by(module, given),
          label: trigger.title,
          start_key: trigger.start_key,
          hold: given[:hold],
          skipped: given[:skipped],
          signal_depth: given[:depth]
        }
      }
    )
    |> case do
      {:ok, %{state: :held} = run} -> held(run, trigger)
      {:ok, %{state: :skipped} = run} -> {:skipped, run.error, run}
      {:ok, run} -> {:started, nil, run}
      {:error, error} -> {:failed, sentence(error)}
    end
  end

  defp held(run, trigger) do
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

  defp store(trigger, workflow, source, outcome, note, run, given) do
    attributes = %{
      source: source,
      kind: trigger.type,
      event_id: given[:event_id],
      outcome: outcome,
      note: note && String.slice(note, 0, 500),
      payload: given[:payload] || %{},
      sandbox: given[:sandbox] == true,
      trigger_id: trigger.id,
      workflow_id: workflow.id,
      run_id: run && run.id
    }

    Signal
    |> Ash.Changeset.for_create(:store, attributes, tenant: trigger.site_id, context: @engine)
    |> Ash.create()
  end
end
