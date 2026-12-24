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
  alias MishkaAutomation.Builder.Page
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @doc "Opens the draft of `workflow` for `person`, the calling process as their page."
  @spec open!(map(), map()) :: Assistant.document()
  def open!(workflow, person) do
    ExUnit.Callbacks.on_exit(&close_all/0)
    {:ok, page} = Page.open(workflow, person)
    page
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
