# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.AssistantPage do
  @moduledoc """
  The page of the workflow builder an assistant is asked on (`MishkaAutomation.AI.Assistant`, #323),
  without the page: `install!/0` puts Automation's assistant among the builder's for the calling test,
  and `open!/2` opens the draft of a workflow for a person as their page does, with the calling
  process as that page, and answers the `t:MishkaAutomation.AI.Assistant.document/0` to ask about.
  """

  use MishkaInstaller.Event.Hook, event: "builder:rails", initial: %{priority: 50}

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaCmsCore.Builder.{Descriptor, Kind}
  alias MishkaCmsCore.Builder.Kind.Info

  defmodule Tab do
    @moduledoc "What draws the assistant's tab: nothing, in a test without a page."
    use Phoenix.LiveComponent

    @impl true
    def render(assigns), do: ~H"<div></div>"
  end

  @impl true
  def call(%{tabs: tabs} = data), do: {:reply, %{data | tabs: tabs ++ [descriptor()]}}

  defp descriptor do
    {:ok, assistant} =
      Descriptor.builder(%{
        key: Assistant.key(),
        kind: :ai_backend,
        label: "Assistant",
        editors: [WorkflowKind.key()],
        render: Tab
      })

    assistant
  end

  @doc "Installs the assistant for the calling test, which is `async: false`."
  @spec install!() :: :ok
  def install! do
    MishkaCmsCore.Test.Installer.register!(__MODULE__, "builder:rails")
    ExUnit.Callbacks.on_exit(&close_all/0)
  end

  @doc "Opens the draft of `workflow` for `person`, the calling process as their page."
  @spec open!(map(), map()) :: Assistant.document()
  def open!(workflow, person) do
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

    # Found at run time, as `Builder.Door` finds it: the released builder may have no such part.
    for assistant <- [MishkaCmsBuilder.Assistant],
        Code.ensure_loaded?(assistant),
        do: :ok = assistant.seat(session.token, person)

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
