# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Page do
  @moduledoc """
  The builder's page of a draft with no browser: what asks the assistant and is not a person's own page, such
  as an example of its suite (`MishkaAutomation.AI.Evals.Builder`).

  `open/2` opens the draft of a workflow for a person as their page does, with the calling process as that page,
  and answers the `t:MishkaAutomation.AI.Assistant.document/0` to ask about. `draft/1` is the draft as the page
  holds it now, `undo/1` the person's Undo and `close/1` the page's end, which the caller always has to say.
  """

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.Builder.Door
  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilderWeb.Canvas
  alias MishkaCmsCore.Builder.Kind
  alias MishkaCmsCore.Builder.Kind.Info

  @doc "Opens the draft of `workflow` for `person`, or says why they may not."
  @spec open(Workflow.t(), map()) :: {:ok, Assistant.document()} | {:error, String.t()}
  def open(%{id: id, site_id: site_id}, person) do
    context = %{actor: person, site_id: site_id, id: id, params: %{"id" => id}, token: nil}

    with {:there, true} <- {:there, Door.there?()},
         {:ok, kind} <- Kind.fetch(WorkflowKind.key()),
         {:ok, canvas} <- kind |> Info.editor_canvas!() |> Canvas.fetch(),
         {:ok, loaded} <- Document.load(context),
         {:ok, session} <-
           DocumentSession.open(%{
             kind: kind,
             document_module: canvas.document_module(),
             resource_id: id,
             site_id: site_id,
             actor_id: person.id,
             document: loaded.document,
             meta: Map.get(loaded, :meta, %{}),
             stamp: loaded.stamp
           }) do
      :ok = MishkaCmsBuilder.Assistant.seat(session.token, person)
      {:ok, %{kind: WorkflowKind.key(), id: id, token: session.token}}
    else
      {:error, {sentence, _path}} -> {:error, sentence}
      _no_builder -> {:error, Door.gone()}
    end
  end

  @doc "The draft as the page holds it now."
  @spec draft(Assistant.document()) :: map()
  def draft(%{token: token}) do
    {:ok, session} = DocumentSession.fetch(token)
    Document.to_draft(session.document)
  end

  @doc "Takes the last change back, as the person's Undo does."
  @spec undo(Assistant.document()) :: :ok | {:error, term()}
  def undo(%{token: token}) do
    with {:ok, _session} <- DocumentSession.undo(token), do: :ok
  end

  @doc "Closes the page."
  @spec close(Assistant.document()) :: :ok
  def close(%{token: token}), do: DocumentSession.close(token)
end
