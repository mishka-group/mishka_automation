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
    4. the same event id did not start a run within the site's hours (`dedupe_hours`, when the
       trigger keeps `dedupe`), else `repeated`;
    5. the workflow was not started more than the site's `per_minute` times by its triggers in
       the last minute, else `skipped`;
    6. the workflow has no run going, else `already_running`; the checks, the start and the
       signal run in one Ash transaction holding a Postgres advisory lock on the workflow
       (`pg_advisory_xact_lock`, released as it ends), so two events of one workflow arriving at
       the same instant start one run: the second waits on the lock, then sees the first one's
       run (`already_running`) or its signal (`repeated`);
    7. someone to run as: the workflow's owner, else the person who added the trigger, else
       `failed`.

  Then it starts the run with `MishkaAutomation.start_run` only, as that person, with what the
  trigger's type says started it (`started_by/0`) and the trigger's title; the run's own checks
  (`MishkaAutomation.Engine.BeforeStart`: the site switch, plugins such as a budget) and the
  workflow's input shape still hold, and their sentence is the signal's note (`failed`).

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
    * `[:mishka_cms, :automation_trigger, :unmatched]` (`unmatched_event/0`) when a CMS event or a
      named signal reached no trigger (none listens, or none's "Only when" held,
      `MishkaAutomation.Resources.Actions.SignalTriggers`), with the measurement `:listening` (how
      many listen on it) and the metadata `:site_id`, `:kind` (`"event"` or `"signal"`), `:name`
      and `:event_id`; a `Logger.debug` line says the same. It stores no signal: every CMS write
      would otherwise fill the site's log.
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Plugins, Run, Signal}
  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomation.Triggers.Defaults

  @engine %{private: %{ash_oban?: true}}
  @fired [:mishka_cms, :automation_trigger, :fired]
  @unmatched [:mishka_cms, :automation_trigger, :unmatched]
  @going [:queued, :running, :waiting]
  @lock_space 0x4D41_7472

  @doc "Attach to it to hear every signal stored, with its outcome (see the moduledoc)."
  @spec fired_event() :: [atom()]
  def fired_event, do: @fired

  @doc "Attach to it to hear a CMS event or a named signal that no trigger took (see the moduledoc)."
  @spec unmatched_event() :: [atom()]
  def unmatched_event, do: @unmatched

  @impl Ash.Resource.Actions.Implementation
  def run(%{action: %{name: :fire}, arguments: %{trigger: trigger} = given}, _opts, _context) do
    module = type_or_manual(trigger.type)
    workflow = workflow(trigger)
    source = given[:source] || module.info().source

    locked(workflow, fn ->
      result =
        with :ok <- live(trigger, workflow),
             :ok <- not_repeated(trigger, given[:event_id]),
             :ok <- not_too_often(workflow),
             :ok <- not_running(workflow),
             {:ok, actor} <- runs_as(workflow, trigger) do
          start(workflow, trigger, module, actor, given)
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

  defp locked(workflow, fun) do
    repo = AshPostgres.DataLayer.Info.repo(Run, :mutate)

    [Run, Signal]
    |> Ash.transact(fn ->
      repo.query!("SELECT pg_advisory_xact_lock($1, $2)", [@lock_space, lock_key(workflow.id)])
      fun.()
    end)
    |> case do
      {:ok, stored} -> stored
      {:error, _error} = error -> error
    end
  end

  defp lock_key(workflow_id), do: :erlang.phash2(workflow_id, 2_147_483_647)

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

  defp live(%{on: false}, _workflow), do: {:skipped, gettext("The trigger is off.")}

  defp live(%{removed_at: at}, _workflow) when not is_nil(at),
    do: {:skipped, gettext("The trigger was removed.")}

  defp live(trigger, workflow) do
    cond do
      not Switch.on?(trigger.site_id) ->
        {:skipped, gettext("Automation is switched off on this site.")}

      workflow.state != :active ->
        {:skipped, gettext("The workflow is not live, so it starts nothing.")}

      true ->
        :ok
    end
  end

  defp not_repeated(%{dedupe: false}, _event_id), do: :ok
  defp not_repeated(_trigger, nil), do: :ok

  defp not_repeated(trigger, event_id) do
    since =
      DateTime.add(DateTime.utc_now(), -Defaults.get("dedupe_hours", trigger.site_id), :hour)

    Signal
    |> Ash.Query.filter(
      trigger_id == ^trigger.id and event_id == ^event_id and outcome == :started and
        inserted_at >= ^since
    )
    |> Ash.exists?(tenant: trigger.site_id, authorize?: false)
    |> case do
      true -> {:repeated, gettext("The same event arrived before, so it started nothing.")}
      false -> :ok
    end
  end

  defp not_too_often(workflow) do
    limit = Defaults.get("per_minute", workflow.site_id)
    since = DateTime.add(DateTime.utc_now(), -60, :second)

    count =
      Run
      |> Ash.Query.filter(
        workflow_id == ^workflow.id and started_by_kind != :person and inserted_at >= ^since
      )
      |> Ash.count!(tenant: workflow.site_id, authorize?: false)

    case count >= limit do
      true ->
        {:skipped, gettext("Over %{count} starts a minute; it waits for the next.", count: limit)}

      false ->
        :ok
    end
  end

  defp not_running(workflow) do
    Run
    |> Ash.Query.filter(workflow_id == ^workflow.id and state in ^@going)
    |> Ash.exists?(tenant: workflow.site_id, authorize?: false)
    |> case do
      true -> {:already_running, gettext("Skipped: this workflow is already running.")}
      false -> :ok
    end
  end

  defp runs_as(%{owner_id: id}, _trigger) when is_binary(id), do: person(id)
  defp runs_as(_workflow, %{created_by_id: id}) when is_binary(id), do: person(id)

  defp runs_as(_workflow, _trigger),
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
      context: %{
        automation_trigger: %{started_by: started_by(module, given), label: trigger.title}
      }
    )
    |> case do
      {:ok, run} -> {:started, nil, run}
      {:error, error} -> {:failed, sentence(error)}
    end
  end

  defp started_by(_module, %{sandbox: true}), do: :person
  defp started_by(module, _given), do: module.info().started_by

  defp sentence(%{errors: [_ | _] = errors}), do: Enum.map_join(errors, " ", &Exception.message/1)
  defp sentence(error) when is_exception(error), do: Exception.message(error)
  defp sentence(_error), do: gettext("The run could not start.")

  defp said({:started, nil, run}), do: {:started, nil, run}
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
