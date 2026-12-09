# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.EditorSession do
  @moduledoc """
  Finds the open builder session of one workflow, for the builder tests that read the document
  behind the page.

  Editor sessions are kept per node, so another test module's session may be open at the same
  time; a test asks for its own workflow's session by the workflow id, never for "the" open one.
  """

  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @doc "The open `MishkaCmsBuilder.DocumentSession` of `workflow`."
  @spec session(%{id: String.t()}) :: struct()
  def session(%{id: id}) do
    [session] =
      for token <- EditorSessionState.tokens(),
          {:ok, %DocumentSession{resource_id: ^id} = session} <- [DocumentSession.fetch(token)],
          do: session

    session
  end
end
