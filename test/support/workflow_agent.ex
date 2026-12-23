# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.WorkflowAgent do
  @moduledoc """
  An agent outside that changes a workflow's draft by the hub's own call
  (`MishkaAutomation.Hub.Call.run/4`), agents turned on for the workflow by a person: what the
  assistant's tools do, on any builder, also one without the assistant's door
  (`MishkaAutomation.Builder.Door`).
  """

  alias MishkaAutomation.Hub.Call
  alias MishkaAutomation.Test.{AssistantPage, HubLua}
  alias MishkaAutomationWeb.Builder.WorkflowKind
  alias MishkaCmsBuilder.AgentAccess

  @doc "Turns agents on for `workflow` as `person`, until the calling test ends."
  @spec open!(map(), map()) :: :ok
  def open!(workflow, person) do
    {:ok, _on} = AgentAccess.turn_on({:kind, WorkflowKind.key()}, workflow, person)
    ExUnit.Callbacks.on_exit(&AssistantPage.close_all/0)
  end

  @doc "Calls the hub's tool `name` (`workflows.apply`) with `args` as `person`'s agent on `site_id`."
  @spec call(map(), String.t(), String.t(), map()) :: Call.answer()
  def call(person, site_id, name, args) do
    person
    |> HubLua.caller(site_id, read_only: false, calls_a_minute: 1_000)
    |> Call.run(name, args)
  end
end
