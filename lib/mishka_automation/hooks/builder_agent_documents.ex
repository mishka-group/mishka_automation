# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BuilderAgentDocuments do
  @moduledoc """
  Names the workflows whose agent switch is on, and offers the ones a person may turn it on for, in
  the "Open to agents" section the builder adds to the MCP hub (`MishkaCmsBuilder.OpenToAgents`,
  ADR 0031): on the builder's `"builder:agent:documents"` event for the workflow builder's kind
  (`"automation.workflow"`), the noun "Workflow" and each workflow as
  `%{id, name, site_id, path, archived}`, `path` its builder (`MishkaAutomationWeb.Routes.builder_path/1`).

  The workflows are read as the person asking, scoped as every workflow picker is
  (`MishkaAutomationWeb.Pickers.workflows/2`): a site admin's own site's, a master's every site's,
  never a template's try-out copy. Named by `ids`, the ones asked for; with `ids: nil`, every one
  whose name holds `search`, or, with no `search`, the ones agents may be turned on for, none of them
  archived; with `ids: []`, the noun alone and no read. One read, whatever the number of workflows. A
  deleted one takes its switch with it (`MishkaAutomation.Resources.Changes.CloseToAgents`).
  """
  use MishkaInstaller.Event.Hook, event: "builder:agent:documents", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Builder.WorkflowKind
  alias MishkaAutomationWeb.{Pickers, Routes}
  alias MishkaCmsCore.EveryPage

  @impl true
  def call(%{kind: kind, documents: documents} = payload) when is_list(documents) do
    case kind == WorkflowKind.key() do
      true ->
        {:reply,
         %{payload | noun: gettext_noop("Workflow"), documents: documents ++ workflows(payload)}}

      false ->
        {:reply, payload}
    end
  end

  def call(payload), do: {:reply, payload}

  @doc """
  The workflows `payload` asks for, as `%{id, name, site_id, path, archived}`, read as `payload.actor`:
  none for `ids: []` or nobody, the ones `ids` names, every one whose name holds `search`, or every one
  that is not archived.
  """
  @spec workflows(map()) :: [map()]
  def workflows(%{ids: []}), do: []
  def workflows(%{actor: nil}), do: []

  def workflows(%{actor: actor} = payload) do
    Workflow
    |> Ash.Query.for_read(:pick, %{}, actor: actor)
    |> Pickers.workflows(%{current_user: actor})
    |> named(payload)
    |> Ash.Query.select([:id, :name, :site_id, :state])
    |> EveryPage.read(actor: actor)
    |> case do
      {:ok, found} -> Enum.map(found, &document/1)
      {:error, _refused} -> []
    end
  end

  defp named(query, %{ids: ids}) when is_list(ids) do
    case Enum.filter(ids, &match?({:ok, _uuid}, Ecto.UUID.cast(&1))) do
      [] -> Ash.Query.filter(query, false)
      valid -> Ash.Query.filter(query, id in ^valid)
    end
  end

  defp named(query, %{search: search}) when is_binary(search) and search != "",
    do: Ash.Query.filter(query, contains(string_downcase(name), ^String.downcase(search)))

  defp named(query, %{search: nil}), do: Ash.Query.filter(query, state != :archived)
  defp named(query, _every), do: query

  defp document(workflow),
    do: %{
      id: workflow.id,
      name: workflow.name,
      site_id: workflow.site_id,
      path: Routes.builder_path(workflow.id),
      archived: workflow.state == :archived
    }
end
