# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Snapshot do
  @moduledoc """
  The workflow builder's `snapshot/2` (`MishkaCmsCore.Builder.Kind.Document`): a named draft
  (`MishkaAutomation.WorkflowDraft`), a published version (`MishkaAutomation.Version`) or the live
  version, as a graph the builder draws read-only ("Look at it") or puts in place of the working
  draft as one undo step ("Open", "Use it as the draft", "Start again from the live version").

  | `ref` | What | Its name |
  |---|---|---|
  | `{:draft, id}` | the named draft's draft | its name |
  | `{:version, id}` | the version's draft (`MishkaAutomation.Workflow.Draft.of/1`) | `v<n>` |
  | `:live` | the live version's | `v<n>` |

  Each reads as the actor in the workflow's site, so a draft or a version of another workflow or
  another site is not found. The workflow's own run limit rides with it, as on load
  (`MishkaAutomationWeb.Builder.Document.with_run_limit/1`), and a draft never placed by the
  builder is tidied into columns.

  The graph carries its name in its `meta` (`"snapshot"`, read by `looked/1`), which a save never
  writes (`MishkaAutomationWeb.Builder.Document.to_draft/1` keeps only `meta["draft"]`). The rail's
  forms, which keep their first values while one part is chosen, start again when it changes, so
  "Look at it" shows the looked-at version's fields and not the draft's.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Version, Workflow, WorkflowDraft}
  alias MishkaAutomation.Workflow.{Definition, Draft}
  alias MishkaAutomationWeb.Builder.Document
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsBuilder.Graph.Layout

  @typedoc "What `snapshot/2` is asked for."
  @type ref :: {:draft, String.t()} | {:version, String.t()} | :live

  @doc "The snapshot `ref` names, as plain graph data and its name, or why it cannot be had."
  @spec snapshot(ref(), map()) :: {:ok, map(), String.t()} | {:error, String.t()}
  def snapshot(ref, %{id: id, actor: actor}) when is_binary(id) do
    with {:ok, workflow} <- workflow(id, actor),
         {:ok, draft, label} <- found(ref, workflow, actor),
         {:ok, graph} <- drawn(draft, workflow.max_run_seconds) do
      dumped = Graph.dump(graph)
      {:ok, put_in(dumped, [:meta, "snapshot"], label), label}
    end
  end

  def snapshot(_ref, _ctx), do: {:error, gone()}

  defp workflow(id, actor) do
    case Ash.get(Workflow, id, action: :read_any, actor: actor, load: [:live_version]) do
      {:ok, workflow} -> {:ok, workflow}
      {:error, _refused} -> {:error, gone()}
    end
  end

  defp found({:draft, id}, workflow, actor) do
    case Ash.get(WorkflowDraft, id, actor: actor, tenant: workflow.site_id) do
      {:ok, %{workflow_id: workflow_id} = named} when workflow_id == workflow.id ->
        {:ok, named.draft, named.name}

      _gone ->
        {:error, gettext("That draft is gone.")}
    end
  end

  defp found({:version, id}, workflow, actor) do
    case Ash.get(Version, id, actor: actor, tenant: workflow.site_id) do
      {:ok, %{workflow_id: workflow_id} = version} when workflow_id == workflow.id ->
        versioned(version)

      _gone ->
        {:error, gettext("That version is not one of this workflow's.")}
    end
  end

  defp found(:live, %{live_version: %Version{} = version}, _actor), do: versioned(version)

  defp found(:live, _workflow, _actor),
    do: {:error, gettext("It has never been published, so there is no live version.")}

  defp found(_ref, _workflow, _actor), do: {:error, gone()}

  defp versioned(version) do
    case Definition.builder(version.definition) do
      {:ok, definition} ->
        {:ok, Draft.of(definition), gettext("v%{n}", n: version.number)}

      {:error, _errors} ->
        {:error, gettext("This version could not be read.")}
    end
  end

  @doc """
  `draft` as the builder's graph, with the workflow's own run limit `max_run_seconds` beside its
  trigger, and tidied into columns when the builder never placed it.
  """
  @spec drawn(map(), integer() | nil) :: {:ok, Graph.t()} | {:error, String.t()}
  def drawn(draft, max_run_seconds) do
    %{draft: draft, max_run_seconds: max_run_seconds}
    |> Document.with_run_limit()
    |> Document.to_graph()
    |> Graph.builder()
    |> case do
      {:ok, graph} -> {:ok, placed(graph, draft)}
      {:error, _errors} -> {:error, gettext("That could not be drawn: two parts share a name.")}
    end
  end

  @doc """
  The name of the snapshot a builder session's document is (`"v1"`, a named draft's name), or
  `nil` for the working draft.
  """
  @spec looked(map()) :: String.t() | nil
  def looked(%{document: %{meta: %{"snapshot" => label}}}), do: label
  def looked(_session), do: nil

  defp placed(graph, %{"metadata" => %{"placed" => true}}), do: graph
  defp placed(graph, _draft), do: Layout.tidy(graph)

  defp gone, do: gettext("That could not be opened.")
end
