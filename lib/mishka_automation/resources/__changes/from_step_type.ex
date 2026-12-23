# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.FromStepType do
  @moduledoc """
  The draft "Run it once in the sandbox" of the One step type page makes
  (`:create_step_type_try`, `MishkaAutomation.StepType.Page.TryRun`): one step of the step type
  `step_type`, with the name `step_name`, the id `output` (later steps read it by that name) and
  the settings the window's form holds, built as the builder posts them
  (`MishkaCmsCoreWeb.Forms.GuardedKeys.cast/2`), started by hand. The step is tried once
  (`retry.max_attempts` 1), so the run ends with the step's first answer.

  The workflow is a try (`template_try`): never listed, dropped with its runs when the window
  runs it again, and with the page otherwise. It is named for the try, at level 1, with the step
  type's key in the draft's `metadata.step_type_try`, and goes to the project a template with no
  group would go to (`MishkaAutomation.Resources.Changes.FromTemplate.projects/3`): the first the
  person may edit. A site with none is told to make one, on `:project_id`; a key no step type has
  is refused on `:step_type`; a person who may not make workflows at all (no workflow permission,
  as the Workflow policy asks) is refused as the policy would refuse them, before any project is
  looked for. `MishkaAutomation.Resources.Changes.StartDraft` then keeps the draft
  as a new workflow keeps one.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Resources.Changes.FromTemplate
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Forms.GuardedKeys

  @areas ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]

  @impl true
  def change(changeset, _opts, context) do
    key = Changeset.get_argument(changeset, :step_type)

    with :ok <- may_make(context.actor),
         {:ok, module} <- step_type(key),
         {:ok, project_id} <- project(changeset.tenant, context.actor) do
      name = name(Changeset.get_argument(changeset, :step_name))

      changeset
      |> Changeset.set_argument(:draft, draft(changeset, key, module, name))
      |> Changeset.force_change_attributes(%{
        name: name,
        level: 1,
        project_id: project_id,
        template_try: true
      })
    else
      {:error, error} -> Changeset.add_error(changeset, error)
    end
  end

  defp may_make(actor) do
    case AdminSite.master?(actor) or AccessPermissions.match?(actor, %{}, permissions: @areas) do
      true ->
        :ok

      false ->
        {:error,
         message: gettext("You may not make workflows on this site, so it cannot run here.")}
    end
  end

  defp step_type(key) do
    case Plugins.fetch(:step_types, key) do
      {:ok, module} ->
        {:ok, module}

      :error ->
        {:error,
         field: :step_type,
         message: plain("default", gettext_noop("There is no step type {$type}."), type: key)}
    end
  end

  defp project(site_id, actor) do
    case FromTemplate.projects(site_id, nil, actor) do
      {_projects, id} when is_binary(id) ->
        {:ok, id}

      {[], nil} ->
        {:error,
         field: :project_id, message: gettext("Make a project first: a workflow belongs to one.")}
    end
  end

  defp name(step_name) do
    limit =
      Ash.Resource.Info.attribute(MishkaAutomation.Workflow, :name).constraints[:max_length]

    String.slice(plain("default", gettext_noop("Try of {$step}"), step: step_name), 0, limit)
  end

  defp draft(changeset, key, module, name) do
    step = %{
      "id" => Changeset.get_argument(changeset, :output),
      "group" => "main",
      "type" => key,
      "name" => Changeset.get_argument(changeset, :step_name),
      "settings" => settings(module, Changeset.get_argument(changeset, :settings)),
      "retry" => %{"max_attempts" => 1}
    }

    %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => gettext("Main")}],
      "steps" => [step],
      "limits" => %{"level" => 1},
      "metadata" => %{"step_type_try" => key}
    }
  end

  defp settings(module, settings) do
    case Plugins.values(module).settings do
      nil -> settings || %{}
      shape -> GuardedKeys.cast(settings || %{}, shape)
    end
  end
end
