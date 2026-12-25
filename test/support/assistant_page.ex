# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.AssistantPage do
  @moduledoc """
  The page of the workflow builder an assistant is asked on (`MishkaAutomation.AI.Assistant`, #323),
  without the page: `open!/2` opens the draft of a workflow for a person as their page does, with the
  calling process as that page, and answers the `t:MishkaAutomation.AI.Assistant.document/0` to ask
  about; `open_page!/2` does so for a page of the page editor (#327). The sessions are closed when the test ends, which is `async: false`.
  """

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.Builder.Page
  alias MishkaCmsBuilder.{DocumentSession, EditorSession}
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaCmsCore.Runtime.Authoring.Section

  @doc "Opens the draft of `workflow` for `person`, the calling process as their page."
  @spec open!(map(), map()) :: Assistant.document()
  def open!(workflow, person) do
    ExUnit.Callbacks.on_exit(&close_all/0)
    {:ok, page} = Page.open(workflow, person)
    page
  end

  @doc "Opens the page `page` in the page editor for `person`, the calling process as their page."
  @spec open_page!(map(), map()) :: Assistant.document()
  def open_page!(page, person) do
    ExUnit.Callbacks.on_exit(&close_all/0)
    status = Section.editing_status("page", page, [])

    {:ok, session} =
      EditorSession.open(%{
        section: Section.to_underscored("page"),
        resource_id: page.id,
        site_id: page.site_id,
        actor_id: person.id,
        status: status,
        template: Section.template("page", page, status: status)
      })

    :ok = MishkaCmsBuilder.Assistant.seat(session.token, person)

    %{kind: "page", id: page.id, token: session.token}
  end

  @doc "Closes every editor session of the node."
  @spec close_all() :: :ok
  def close_all do
    for token <- EditorSessionState.tokens() do
      case DocumentSession.fetch(token) do
        {:ok, _session} -> DocumentSession.close(token)
        _a_page -> EditorSession.close(token)
      end
    end

    :ok
  end
end
