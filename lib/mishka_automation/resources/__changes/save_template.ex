# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SaveTemplate do
  @moduledoc """
  What a template saved from a workflow keeps (`MishkaAutomation.SavedTemplate`): the workflow's
  draft, read as the person who saves it (a workflow they may not read is refused), with every
  value under a name that reads like a secret dropped, and the machine a step names, who may use it (`who`: the workflow's
  project, or its whole site), and the input of its newest run as the sample its sandbox try uses.
  The workflow must be of the site the template is saved on (the tenant: the person's own, or the
  site a master names); one of another site is not one they may read.

  `MishkaAutomation.Resources.Changes.RefreshTemplate` takes the same copy again through
  `read_workflow/2` and `snapshot/1`.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Coding.Machines.Named
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Resources.Changes.Helpers
  alias MishkaAutomation.Workflow.RunsOn

  @hidden "[hidden]"

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> Helpers.foreseen(&keep(&1, context.actor))
    |> Changeset.before_action(&keep(&1, context.actor))
  end

  defp keep(changeset, actor) do
    who = Changeset.get_argument(changeset, :who) || :project

    with {:ok, workflow} <- read_workflow(Changeset.get_argument(changeset, :workflow_id), actor),
         true <- workflow.site_id == changeset.tenant || :error do
      attributes = Map.put(scope(who, workflow), :from_workflow_id, workflow.id)

      Changeset.force_change_attributes(changeset, Map.merge(attributes, snapshot(workflow)))
    else
      :error -> Changeset.add_error(changeset, field: :workflow_id, message: not_readable())
    end
  end

  defp not_readable, do: gettext("This workflow is not one you may read.")

  defp scope(:project, workflow), do: %{project_id: workflow.project_id}
  defp scope(:site, _workflow), do: %{project_id: nil}

  @doc "The workflow `id` of any site, read as `actor`; `:error` when it is gone or not readable."
  @spec read_workflow(String.t() | nil, map() | nil) ::
          {:ok, MishkaAutomation.Workflow.t()} | :error
  def read_workflow(id, actor) do
    case Ash.get(MishkaAutomation.Workflow, id, action: :read_any, actor: actor) do
      {:ok, workflow} -> {:ok, workflow}
      {:error, _error} -> :error
    end
  end

  @doc """
  What a template keeps of `workflow`: its draft with every secret dropped, and the input of its
  newest run as the sample its sandbox try uses.
  """
  @spec snapshot(MishkaAutomation.Workflow.t()) :: %{draft: map(), sample_input: map()}
  def snapshot(workflow),
    do: %{draft: clean(workflow.draft || %{}), sample_input: sample_input(workflow)}

  defp sample_input(workflow) do
    MishkaAutomation.Run
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.select([:input])
    |> Ash.read_one(tenant: workflow.site_id, authorize?: false)
    |> case do
      {:ok, %{input: %{} = input}} -> clean_map(input)
      _none -> %{}
    end
  end

  @doc """
  `draft` with every value under a name that reads like a secret dropped from its steps, and the machines they
  name (`MishkaAutomation.Coding.Machines.Named.without/1`).
  """
  @spec clean(map()) :: map()
  def clean(draft) do
    draft
    |> Map.update("steps", [], &clean_steps/1)
    |> Map.replace_lazy("groups", &clean_groups/1)
    |> Map.update("triggers", nil, &clean_triggers/1)
  end

  defp clean_steps(steps) when is_list(steps) do
    Enum.map(steps, fn
      %{"settings" => %{} = settings} = step ->
        step |> Map.put("settings", clean_map(settings)) |> Named.without()

      step ->
        step
    end)
  end

  defp clean_steps(steps), do: steps

  defp clean_groups(groups) when is_list(groups), do: Enum.map(groups, &anywhere/1)
  defp clean_groups(groups), do: groups

  # A group's one machine is of this project; the server runner is of the whole site.
  defp anywhere(%{"runs_on" => runs_on} = group) do
    if runs_on in [RunsOn.server(), RunsOn.model()], do: group, else: Map.delete(group, "runs_on")
  end

  defp anywhere(group), do: group

  defp clean_triggers(triggers) when is_list(triggers), do: Enum.map(triggers, &clean_trigger/1)
  defp clean_triggers(triggers), do: triggers

  defp clean_trigger(%{"settings" => %{} = settings} = trigger),
    do: Map.put(trigger, "settings", clean_map(settings))

  defp clean_trigger(trigger), do: trigger

  defp clean_map(map), do: map |> Lines.received() |> dropped()

  defp dropped(%{} = map) do
    for {key, value} <- map, value != @hidden, into: %{}, do: {key, dropped(value)}
  end

  defp dropped(list) when is_list(list), do: Enum.map(list, &dropped/1)
  defp dropped(value), do: value
end
