# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.AbilitiesTest do
  @moduledoc """
  The editor, its assistant and the agents of the MCP hub do the same to a workflow (#451): what the
  editor has and `MishkaAutomation.Builder.Abilities` does not name fails here, by its name.
  """
  # The catalogue and the installer's plugins are the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.Builder.{Abilities, Agent, AgentOp, Typed}
  alias MishkaAutomation.Hooks.WorkflowPage
  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.Builder.WorkflowKind
  alias MishkaCmsBuilder.Graph

  # No forms: what an agent calls itself.
  @agents [Agent, MishkaAutomation.Builder.PageParts]

  defp ops, do: Enum.map(AgentOp.ops(), & &1.op)
  defp ways, do: Map.values(Abilities.all())

  defp forms(prefix) do
    for form <- Ash.Domain.Info.resources(MishkaAutomation),
        form |> inspect() |> String.starts_with?(prefix),
        form not in @agents,
        do: form
  end

  # The words of `said` that are no name of `known`.
  defp strangers(said, known), do: said |> Enum.uniq() |> Enum.reject(&(&1 in known))

  test "every form of the editor and of a workflow's page names the way an AI does the same" do
    assert forms("MishkaAutomation.Builder.") -- Map.keys(Abilities.forms()) == []

    assert Enum.sort(forms("MishkaAutomation.Workflow.Page.")) ==
             Enum.sort(Map.keys(Abilities.page_forms()))
  end

  test "every kind of op the canvas makes, and every entry of the page's menu, is named" do
    assert Enum.sort(Graph.Op.kinds()) == Enum.sort(Map.keys(Abilities.canvas()))
    assert for(%{key: key} <- WorkflowPage.menu(), do: key) -- Map.keys(Abilities.presses()) == []
  end

  test "the Setup form of every step type Automation ships is set_up_step" do
    own =
      for type <- Plugins.all(:step_types),
          form = Typed.setup_form(type),
          form |> inspect() |> String.starts_with?("MishkaAutomation."),
          form |> inspect() |> String.contains?(".Test.") |> Kernel.not(),
          uniq: true,
          do: form

    assert [_one, _two | _more] = own
    for form <- own, do: assert({form, Abilities.forms()[form]} == {form, {:op, ["set_up_step"]}})
  end

  test "the ops and the tools it names are there, and every op of workflows.apply is named" do
    named = for {:op, names} <- ways(), name <- names, do: name
    assert strangers(named, ops()) == []
    assert ops() -- named == []

    tools = Enum.map(Catalog.tools(), & &1.name)
    outside = for {:outside, names, _why} <- ways(), name <- names, do: name
    own = for {:tool, names} <- ways(), name <- names, do: name
    assert strangers(outside ++ own, tools) == []

    given =
      Assistant.settings(%{
        subject: %{kind: WorkflowKind.key(), site_id: Ash.UUID.generate()},
        job: "assistant"
      }).tools

    assert strangers(own, given) == []
    assert strangers(given, own ++ ["workflows.apply", "workflows.read_graph"]) == []
  end

  test "what an agent reads of workflows.apply names every op, and each way out has its reason" do
    %{description: told} = Ash.Resource.Info.action(Agent, :apply)
    assert Enum.reject(ops(), &String.contains?(told, &1)) == []

    for {what, way} <- Abilities.all(),
        do: assert({what, String.length(Abilities.said(way)) > 15} == {what, true})
  end
end
