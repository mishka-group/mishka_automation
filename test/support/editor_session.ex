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

  import ExUnit.Assertions, only: [assert_receive: 1]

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

  @doc """
  Waits until the builder wrote what was typed for `workflow` into its draft: the page saves in a
  process of its own, a change after the other, so the draft may lag behind the page. Call it before
  the draft is read.
  """
  @spec written!(%{id: String.t()}) :: :ok
  def written!(workflow) do
    token = session(workflow).token
    :ok = DocumentSession.subscribe(token)
    await_written(token)
  end

  defp await_written(token) do
    case DocumentSession.fetch(token) do
      {:ok, %{dirty?: true}} ->
        assert_receive {:builder_session, ^token, {:saved, :each_change}}
        await_written(token)

      {:ok, _written} ->
        :ok
    end
  end
end
