# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SaveTemplate do
  @moduledoc """
  What a template saved from a workflow keeps (`MishkaAutomation.SavedTemplate`): the workflow's
  draft, read as the person who saves it (a workflow they may not read is refused), with every
  value under a name that reads like a secret dropped, who may use it (`who`: the workflow's
  project and site, its site alone, or, for a master only, every site, which keeps neither), and
  the input of its newest run as the sample its sandbox try uses.

  `MishkaAutomation.Resources.Changes.RefreshTemplate` takes the same copy again through
  `read_workflow/2` and `snapshot/1`.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Engine.Lines
  alias MishkaCmsCore.Accounts.AdminSite

  @hidden "[hidden]"

  @impl true
  def change(changeset, _opts, context) do
    Changeset.before_action(changeset, &keep(&1, context.actor))
  end

  defp keep(changeset, actor) do
    who = Changeset.get_argument(changeset, :who) || :project

    with :ok <- who_allowed(who, actor),
         {:ok, workflow} <- read_workflow(Changeset.get_argument(changeset, :workflow_id), actor) do
      attributes = Map.put(scope(who, workflow), :from_workflow_id, workflow.id)

      Changeset.force_change_attributes(changeset, Map.merge(attributes, snapshot(workflow)))
    else
      {:error, field, message} -> Changeset.add_error(changeset, field: field, message: message)
      :error -> Changeset.add_error(changeset, field: :workflow_id, message: not_readable())
    end
  end

  defp not_readable, do: gettext("This workflow is not one you may read.")

  defp who_allowed(:every_site, actor) do
    case AdminSite.master?(actor) do
      true -> :ok
      false -> {:error, :who, gettext("Only a master saves a template for every site.")}
    end
  end

  defp who_allowed(_who, _actor), do: :ok

  defp scope(:project, workflow),
    do: %{site_id: workflow.site_id, project_id: workflow.project_id}

  defp scope(:site, workflow), do: %{site_id: workflow.site_id, project_id: nil}
  defp scope(:every_site, _workflow), do: %{site_id: nil, project_id: nil}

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

  @doc "`draft` with every value under a name that reads like a secret dropped from its steps."
  @spec clean(map()) :: map()
  def clean(draft) do
    steps =
      draft
      |> Map.get("steps", [])
      |> Enum.map(fn
        %{"settings" => %{} = settings} = step -> Map.put(step, "settings", clean_map(settings))
        step -> step
      end)

    draft
    |> Map.put("steps", steps)
    |> Map.update("triggers", nil, &clean_triggers/1)
  end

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
