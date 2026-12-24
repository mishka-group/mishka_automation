# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.StoppedTest do
  @moduledoc """
  A publish is refused while a step's tool is off, Never or under Never allowed, with the way to
  change it (`MishkaAutomation.Tools.Stopped`); a version that is live already stays live.
  """
  use MishkaAutomation.Test.Case, async: true

  import MishkaCmsCore.Test.Admin, only: [create_admin: 1]
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Tools.Stopped

  @tool "knowledge.save"
  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "save",
        "group" => "main",
        "type" => "cms.tool_call",
        "name" => "Save it",
        "settings" => %{
          "tool" => @tool,
          "args" => %{"title" => "Hours", "text" => "Nine to five"}
        }
      }
    ]
  }

  setup :automation_site

  setup ctx do
    workflow =
      create_workflow!(%{project_id: ctx.project.id, name: "Saves", draft: @draft}, opts(ctx))

    %{workflow: workflow, tool: Tools.of(@tool)}
  end

  defp publish(ctx, by), do: MishkaAutomation.publish_workflow(ctx.workflow, %{}, by)

  defp refused(ctx, by) do
    assert {:error, error} = publish(ctx, by)
    error |> Exception.message() |> unmarked()
  end

  test "a tool that is Never or off refuses the publish with the way to change it", ctx do
    master = [actor: create_admin("m#{System.unique_integer([:positive])}@example.com")]

    {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, ctx.tool, :never)

    for by <- [opts(ctx), master ++ [tenant: ctx.site.id]] do
      said = refused(ctx, by)
      assert said =~ "Step Save it: Its tool knowledge.save is set to Never."
      assert said =~ "Change it on the tool's Policy tab"
    end

    {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, ctx.tool, :ask)
    {:ok, _set} = StandIns.set_tool(ctx.admin, ctx.site.id, ctx.tool, false)
    assert refused(ctx, opts(ctx)) =~ "Its tool knowledge.save is turned off. Turn it on"

    {:ok, _set} = StandIns.set_tool(ctx.admin, ctx.site.id, ctx.tool, true)
    {:ok, _rule} = MishkaAutomation.block_step("knowledge.*", "A person does it.", opts(ctx))
    assert refused(ctx, opts(ctx)) =~ "This site never allows the tool knowledge.save."
  end

  test "what is live stays live once its tool is off, and is not published again", ctx do
    {:ok, live} = publish(ctx, opts(ctx))
    {:ok, _set} = StandIns.set_tool(ctx.admin, ctx.site.id, ctx.tool, false)

    assert {:error, _refused} = MishkaAutomation.publish_workflow(live, %{}, opts(ctx))

    assert {:error, error} =
             MishkaAutomation.restore_workflow(live, live.live_version_id, %{}, opts(ctx))

    assert error |> Exception.message() |> unmarked() =~ "is turned off"

    assert %{state: :active, live_version_id: version} =
             Ash.get!(MishkaAutomation.Workflow, live.id, opts(ctx))

    assert version == live.live_version_id
  end

  test "a draft with no such step reads nothing", ctx do
    draft = put_in(@draft, ["steps", Access.at(0), "type"], "http")

    assert {[], []} =
             queries(fn ->
               Stopped.of_workflow(draft, ctx.site.id, ctx.workflow.id, ctx.admin)
             end)
  end
end
