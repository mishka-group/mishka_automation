# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Notifiers.TellOwner do
  @moduledoc """
  What a workflow's owner hears about its runs, an Ash notifier on `MishkaAutomation.Run`, run once
  the run is saved (#56, "Tell the owner: about failures and held runs").

    * A run that fails (the engine's `:advance` ended it failed, or its job failed for good,
      `:fail`) puts `automation:run:failed` in the owner's bell.
    * A run made `held` (its workflow or its site has no free slot, `held_for`) puts
      `automation:run:held` there, once per held spell of its workflow: only the run that is
      held while none of the workflow's runs waits tells (`held_spell: :first` in its create's
      context, `MishkaAutomation.Resources.Actions.Fire.hold/1`); the runs held behind it tell
      nothing, until every one was released and a run is held again. No read is added for it:
      `Fire.hold/1` already asks whether older runs of the workflow wait.

  Each links to the run's page (`MishkaAutomationWeb.Routes.run_path/1`) and names the run's number
  and its workflow, through the core's `MishkaCmsCore.Notify.deliver/2`. A run is told once: only
  the change into `failed` tells, so a job that fails a run already failed tells nothing more, and a
  run is made `held` once, when it is created. A sandbox run, a run that ended well or one a person
  stopped tells nobody, and neither does a workflow with no owner.

  The workflow's `tell_owner` says how: `:admin` the bell alone, `:email` the bell and an email to
  the owner (`MishkaCmsCore.Mail.deliver/2`, through the site's own provider, purpose
  `automation_run_failed` or `automation_run_held`, about the run), `:chat` the bell until chat
  channels come. The email follows the core's own choice, as the bell's does: none when the site
  turned the type off (`MishkaCmsCore.Notify.setting_key/1`, a switch on the Settings page,
  `MishkaAutomation.Hooks.NoticeSettings`) or the owner turned it off for
  themselves (`MishkaCmsCore.Notify.user_setting_key/1`).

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

  require Ash.Query

  alias MishkaAutomation.Resources.Actions.Fire
  alias MishkaCmsCore.{Mail, Notify, Settings}
  alias MishkaCmsCore.Runtime.States.SiteState

  @told [:mishka_cms, :automation_run, :owner_told]
  @source "mishka_automation"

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
        data: %{state: :held} = run,
        changeset: %{context: %{held_spell: :first}}
      }),
      do: tell(run, :held)

  def notify(_notification), do: :ok

  defp tell(run, kind) do
    case workflow(run) do
      %{owner_id: owner_id} = workflow when is_binary(owner_id) ->
        {type, _title, _severity, _icon} = Map.fetch!(@kinds, kind)
        body = body(kind, run, workflow)
        bell(run, kind, body, owner_id)
        email? = email(workflow.tell_owner, run, kind, type, body, owner_id)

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
    |> Ash.Query.select([:id, :name, :owner_id, :tell_owner])
    |> Ash.read_one(tenant: run.site_id, authorize?: false)
    |> case do
      {:ok, workflow} -> workflow
      {:error, _error} -> nil
    end
  end

  defp bell(run, kind, body, owner_id) do
    {type, title, severity, icon} = Map.fetch!(@kinds, kind)

    Notify.deliver(
      %{
        type: type,
        title: title,
        body: body,
        icon: icon,
        severity: severity,
        link: MishkaAutomationWeb.Routes.run_path(run.id),
        source: @source,
        metadata: %{"run_id" => run.id, "workflow_id" => run.workflow_id}
      },
      user: owner_id,
      site_id: run.site_id
    )
  end

  defp body(:failed, %{error: error} = run, workflow) when is_binary(error) and error != "",
    do:
      gettext("Run #%{number} of \"%{workflow}\" stopped: %{error}",
        number: run.number,
        workflow: workflow.name,
        error: error
      )

  defp body(:failed, run, workflow),
    do:
      gettext("Run #%{number} of \"%{workflow}\" failed.",
        number: run.number,
        workflow: workflow.name
      )

  defp body(:held, run, workflow),
    do:
      gettext("Run #%{number} of \"%{workflow}\" waits: %{why}",
        number: run.number,
        workflow: workflow.name,
        why: Fire.held_note(run)
      )

  defp email(:email, run, kind, type, body, owner_id) do
    with true <- Settings.get(Notify.setting_key(type), true, run.site_id),
         true <- Settings.get_user(Notify.user_setting_key(type), owner_id, true),
         {:ok, %{email: address}} <-
           Ash.get(MishkaCmsCore.Accounts.User, owner_id, authorize?: false) do
      {_type, title, _severity, _icon} = Map.fetch!(@kinds, kind)
      subject = Gettext.gettext(MishkaCmsCore.Gettext, title)
      link = address(run)

      run.site_id
      |> Mail.email(
        to: to_string(address),
        subject: subject,
        html: "<p>#{escape(body)}</p><p><a href=\"#{escape(link)}\">#{escape(link)}</a></p>",
        text: body <> "\n\n" <> link
      )
      |> Mail.deliver(
        site_id: run.site_id,
        purpose: "automation_run_#{kind}",
        idempotency_key: "automation_run_#{kind}/#{run.id}",
        about: {MishkaAutomation.Run, run.id}
      )

      true
    else
      _no_email -> false
    end
  end

  defp email(_admin_or_chat, _run, _kind, _type, _body, _owner_id), do: false

  # The run's page on its site's own address, so the link in the email opens where the bell's does.
  defp address(run) do
    path = MishkaAutomationWeb.Routes.run_path(run.id)

    case SiteState.get!(run.site_id) do
      %{host: host} when is_binary(host) and host != "" ->
        MishkaCmsCore.Helpers.site_url(host, path)

      _gone ->
        path
    end
  end

  defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
