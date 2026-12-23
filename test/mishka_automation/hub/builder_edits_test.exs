# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.BuilderEditsTest do
  @moduledoc """
  An agent that sends the page builder a wrong edit reads which one it is, which part and what that
  part takes (`MishkaAutomation.Hooks.BuilderEditCheck`), and the tool shows one well formed edit
  of every kind (`MishkaAutomation.Hooks.BuilderEditTool`).
  """
  use MishkaAutomation.Test.Case, async: true
  use MishkaAutomation.Test.HubToolCase

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Hooks.{BuilderEditCheck, BuilderEditTool}
  alias MishkaAutomation.Hub.{Catalog, Hints, Tool}
  alias MishkaCmsCore.Runtime.Authoring.Op

  @node "n1a2b3c4d"
  @tool "builder:document:apply"

  setup do
    people = people!(["admin:dashboard:*"])

    Map.put(
      people,
      :hub,
      caller(people.admin, people.site.id, group: "content", read_only: false)
    )
  end

  defp apply!(ctx, ops) do
    call_tool(ctx.hub, @tool, %{
      "input" => %{
        "source" => "page",
        "id" => Ash.UUID.generate(),
        "label" => "Heading",
        "ops" => ops,
        "dry_run" => true
      }
    })
  end

  test "a wrong edit is named by its place, its part and what that part takes", ctx do
    assert {:refused, {:check, sentence}} =
             apply!(ctx, [
               %{"kind" => "set_text", "node_id" => @node, "text" => "Hello"},
               %{
                 "kind" => "set_style",
                 "node_id" => @node,
                 "bucket" => "phone",
                 "prop" => "color"
               },
               %{"op" => "set_text", "node_id" => @node},
               "delete it"
             ])

    said = unmarked(sentence)
    refute said =~ "Edit 1 of 4"
    assert said =~ "Edit 2 of 4 (set_style)" and said =~ "bucket is one of base, "
    assert said =~ "Edit 3 of 4 (no kind)" and said =~ "kind is one of insert, move, "
    assert said =~ "Edit 4 of 4: an edit is an object"
    assert said =~ "None was made."
  end

  test "well formed edits are left to the builder", ctx do
    assert {:failed, _no_such_page} =
             apply!(ctx, [%{"kind" => "delete", "node_id" => @node}])
  end

  test "the tool shows one well formed edit of every kind" do
    tool = Enum.find(Catalog.tools(), &(&1.name == @tool))
    assert %{"example" => %{"input" => %{"ops" => ops}}} = Hints.put(%{}, tool, Tool.schema(tool))

    assert Enum.sort(Enum.map(ops, & &1["kind"])) ==
             Op.kinds() |> Enum.map(&Atom.to_string/1) |> Enum.sort()

    assert BuilderEditCheck.refused(ops) == nil
    assert ops == BuilderEditTool.examples() |> JSON.encode!() |> JSON.decode!()
    for kind <- Op.kinds(), do: assert(tool.summary =~ to_string(kind))
  end
end
