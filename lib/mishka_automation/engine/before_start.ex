# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.BeforeStart do
  @moduledoc """
  The checks before a run starts (#15), asked by `MishkaAutomation.Run :start`
  (`MishkaAutomation.Resources.Changes.StartRun`) once it has read the workflow. A refused start
  writes nothing and answers the sentence on `workflow_id`.

  In order:

    1. **Permission**: the `:start` action's own policy (a runner of the project, a master).
    2. **Site switch**: Automation is switched off on the site (`MishkaAutomation.Settings.Switch`):
       "Automation is switched off on this site." `MishkaAutomation.Run`'s own validation
       (`Validations.SiteOn`) refuses every create on such a site too; this check answers first
       for a caller that asks before it creates (a trigger).
    3. **Already running**: a start by a trigger (anything but a person by hand) while the workflow
       has a run going (queued, running or waiting) starts nothing: "Skipped: this workflow is
       already running." A person may start one more by hand.
    4. **Level**: the run copies the workflow's level (`level_at_start`); no level refuses a start
       today.
    5. **Plugins**, on the mishka_installer event `"automation:run:before_start"`, in priority
       order, with `%{workflow:, site_id:, actor:, sandbox:, started_by_kind:, input:, refuse: nil}`;
       a plugin refuses with a sentence in `refuse` (and `{:reply, :halt, data}`). A budget check
       is such a plugin. One that raises refuses with a plain sentence.

  ## Telemetry

  `[:mishka_cms, :automation_run, :refused]` when a start is refused, with `:site_id`,
  `:workflow_id` and `:check` (`:site_switch`, `:already_running` or `:plugin`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaInstaller.Event.Hook

  @event MishkaAutomation.Events.run_before_start()
  @going [:queued, :running, :waiting]

  @doc "The event a plugin refuses a start on."
  @spec event() :: String.t()
  def event, do: @event

  @doc "Whether `workflow` may start a run now; the sentence that says why not otherwise."
  @spec check(map(), map()) :: :ok | {:error, String.t()}
  def check(workflow, start) do
    with :ok <- site_switch(workflow),
         :ok <- already_running(workflow, start) do
      plugins(workflow, start)
    end
  end

  defp site_switch(workflow) do
    case MishkaAutomation.Settings.Switch.on?(workflow.site_id) do
      true ->
        :ok

      false ->
        refused(workflow, :site_switch, gettext("Automation is switched off on this site."))
    end
  end

  defp already_running(_workflow, %{started_by_kind: :person}), do: :ok

  defp already_running(workflow, _start) do
    MishkaAutomation.Run
    |> Ash.Query.filter(workflow_id == ^workflow.id and state in ^@going)
    |> Ash.exists?(tenant: workflow.site_id, authorize?: false)
    |> case do
      true ->
        refused(workflow, :already_running, gettext("Skipped: this workflow is already running."))

      false ->
        :ok
    end
  end

  defp plugins(workflow, start) do
    data = Map.merge(start, %{workflow: workflow, site_id: workflow.site_id, refuse: nil})

    case Hook.call(@event, data, raised: :raised) do
      %{refuse: refuse} when is_binary(refuse) and refuse != "" ->
        refused(workflow, :plugin, refuse)

      :raised ->
        refused(workflow, :plugin, gettext("A plugin refused this run before it started."))

      _go ->
        :ok
    end
  end

  defp refused(workflow, check, sentence) do
    :telemetry.execute([:mishka_cms, :automation_run, :refused], %{}, %{
      site_id: workflow.site_id,
      workflow_id: workflow.id,
      check: check
    })

    {:error, sentence}
  end
end
