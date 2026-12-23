# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.AssistantPage do
  @moduledoc """
  The page of the workflow builder an assistant is asked on (`MishkaAutomation.AI.Assistant`, #323),
  without the page: `open!/2` opens the draft of a workflow for a person as their page does, with the
  calling process as that page, and answers the `t:MishkaAutomation.AI.Assistant.document/0` to ask
  about. The sessions are closed when the test ends, which is `async: false`.
  """

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaCmsCore.Builder.Kind
  alias MishkaCmsCore.Builder.Kind.Info

  @doc "Opens the draft of `workflow` for `person`, the calling process as their page."
  @spec open!(map(), map()) :: Assistant.document()
  def open!(workflow, person) do
    ExUnit.Callbacks.on_exit(&close_all/0)
    {:ok, kind} = Kind.fetch(WorkflowKind.key())
    {:ok, canvas} = MishkaCmsBuilderWeb.Canvas.fetch(Info.editor_canvas!(kind))
    id = workflow.id
    site_id = workflow.site_id

    {:ok, loaded} =
      Document.load(%{
        actor: person,
        site_id: site_id,
        id: id,
        params: %{"id" => id},
        token: nil
      })

    {:ok, session} =
      DocumentSession.open(%{
        kind: kind,
        document_module: canvas.document_module(),
        resource_id: id,
        site_id: site_id,
        actor_id: person.id,
        document: loaded.document,
        meta: Map.get(loaded, :meta, %{}),
        stamp: loaded.stamp
      })

    :ok = MishkaCmsBuilder.Assistant.seat(session.token, person)

    %{kind: WorkflowKind.key(), id: id, token: session.token}
  end

  @doc "Closes every editor session of the node."
  @spec close_all() :: :ok
  def close_all do
    for token <- EditorSessionState.tokens(),
        match?({:ok, _session}, DocumentSession.fetch(token)),
        do: DocumentSession.close(token)

    :ok
  end
end
