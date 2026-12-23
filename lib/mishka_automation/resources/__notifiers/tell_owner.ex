# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Notifiers.TellOwner do
  @moduledoc """
  What a workflow's owner hears about its runs, an Ash notifier on `MishkaAutomation.Run`, run once
  the run is saved (#56, "Tell the owner: about failures and held runs").

    * A run that fails (the engine's `:advance` ended it failed, or its job failed for good,
      `:fail`) puts `automation:run:failed` in the owner's bell.
    * A start `held` for something its steps need (`held_for: :needs`) tells what is missing, by whom
      and why, once for each time it is missing (`MishkaAutomation.Engine.Needs.Notice`).
    * A run made `held` (its workflow or its site has no free slot, `held_for`) puts
      `automation:run:held` there, once per held spell of its workflow: only the run that is
      held while none of the workflow's runs waits tells (`held_spell: :first` in its create's
      context, `MishkaAutomation.Resources.Actions.Fire.hold/2`); the runs held behind it tell
      nothing, until every one was released and a run is held again. No read is added for it:
      `Fire.hold/2` already asks whether older runs of the workflow wait.

  Each links to the run's page (`MishkaAutomationWeb.Routes.run_path/1`) and names the run's number
  and its workflow, through the core's `MishkaCmsCore.Notify.deliver/2`. A run is told once: only
  the change into `failed` tells, so a job that fails a run already failed tells nothing more, and a
  run is made `held` once, when it is created. A sandbox run, a run that ended well or one a person
  stopped tells nobody, and neither does a workflow with no owner.

  The workflow's `tell_owner` says how: in the bell, or by email too
  (`MishkaAutomation.Helpers.OwnerNotice`, purpose `automation_run_failed` or
  `automation_run_held`, about the run).

  Every other change of a run (its progress after each step, a wake, a release) reads nothing here:
  a notification is matched by its state alone, and the workflow is read only for a run to tell
  about, one query (and one more for the owner's address when the email goes too).

  ## Telemetry

    * `[:mishka_cms, :automation_run, :owner_told]` (`told_event/0`) after the owner was told, with
      the measurement `:count` (`1`) and the metadata `:site_id`, `:workflow_id`, `:run_id`, `:kind`
      (`:failed` or `:held`) and `:email` (whether an email was handed over too).
  """

  use Ash.Notifier
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Engine.Needs.Notice
  alias MishkaAutomation.Helpers.OwnerNotice
  alias MishkaAutomation.Resources.Actions.Fire

  @told [:mishka_cms, :automation_run, :owner_told]

  # The engine's actions that fail a run; only they need the run as it was, every other action of
  # the run stays atomic.
  @fails [:advance, :fail]

  @kinds %{
    failed:
      {"automation:run:failed", gettext_noop("A run failed"), :error, "hero-exclamation-triangle"},
    held: {"automation:run:held", gettext_noop("A run waits its turn"), :warn, "hero-clock"}
  }

  @doc "The telemetry event of an owner told, see the moduledoc."
  @spec told_event() :: [atom()]
  def told_event, do: @told

  @impl true
  def requires_original_data?(_resource, %{name: name}) when name in @fails, do: true
  def requires_original_data?(_resource, _action), do: false

  @impl true
  def notify(%Ash.Notifier.Notification{data: %{sandbox: true}}), do: :ok

  def notify(%Ash.Notifier.Notification{
        action: %{name: name},
        data: %{state: :failed} = run,
        changeset: %{data: %{state: before}}
      })
      when name in @fails and before != :failed,
      do: tell(run, :failed)

  def notify(%Ash.Notifier.Notification{
        action: %{type: :create},
        data: %{state: :held, held_for: :needs} = run,
        changeset: %{context: %{held_spell: :first}}
      }),
      do: Notice.tell(run.workflow_id, run.site_id, run.needs, :starts)

  def notify(%Ash.Notifier.Notification{
        action: %{type: :create},
        data: %{state: :held} = run,
        changeset: %{context: %{held_spell: :first}}
      }),
      do: tell(run, :held)

  def notify(_notification), do: :ok

  defp tell(run, kind) do
    case workflow(run) do
      %{owner_id: owner_id} = workflow when is_binary(owner_id) ->
        {type, title, severity, icon} = Map.fetch!(@kinds, kind)

        email? =
          OwnerNotice.send(workflow, %{
            type: type,
            title: title,
            body: body(kind, run, workflow),
            severity: severity,
            icon: icon,
            link: MishkaAutomationWeb.Routes.run_path(run.id),
            open: gettext("Open the run"),
            metadata: %{"run_id" => run.id, "workflow_id" => run.workflow_id},
            purpose: "automation_run_#{kind}",
            about: {MishkaAutomation.Run, run.id}
          })

        :telemetry.execute(@told, %{count: 1}, %{
          site_id: run.site_id,
          workflow_id: run.workflow_id,
          run_id: run.id,
          kind: kind,
          email: email?
        })

      _nobody ->
        :ok
    end
  end

  defp workflow(run) do
    MishkaAutomation.Workflow
    |> Ash.Query.filter(id == ^run.workflow_id)
    |> Ash.Query.select([:id, :site_id, :name, :owner_id, :tell_owner])
    |> Ash.read_one(tenant: run.site_id, authorize?: false)
    |> case do
      {:ok, workflow} -> workflow
      {:error, _error} -> nil
    end
  end

  defp body(:failed, %{error: error} = run, workflow) when is_binary(error) and error != "",
    do:
      plain("default", gettext_noop("Run \#{$number} of \"{$workflow}\" stopped: {$error}"),
        number: run.number,
        workflow: workflow.name,
        error: error
      )

  defp body(:failed, run, workflow),
    do:
      plain("default", gettext_noop("Run \#{$number} of \"{$workflow}\" failed."),
        number: run.number,
        workflow: workflow.name
      )

  defp body(:held, run, workflow),
    do:
      plain("default", gettext_noop("Run \#{$number} of \"{$workflow}\" waits: {$why}"),
        number: run.number,
        workflow: workflow.name,
        why: Fire.held_note(run)
      )
end
