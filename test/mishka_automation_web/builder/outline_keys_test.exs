# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.OutlineKeysTest do
  @moduledoc """
  Alt+Up and Alt+Down on a step's row of the Outline (#33): they send the `tree_drop` a drag past the
  next row sends (`MishkaCmsBuilderWeb.Live.KindTree`), so the step changes its place in its group and,
  at the group's end, goes to the group beside it. A trigger's row stays.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomationWeb.Builder.Document
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    step = fn id, group ->
      %{
        "id" => id,
        "group" => group,
        "type" => "delay",
        "name" => "Wait " <> id,
        "settings" => %{"seconds" => 5}
      }
    end

    draft = %{
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "first", "name" => "First"}, %{"key" => "next", "name" => "Next"}],
      "steps" => [step.("a", "first"), step.("b", "first"), step.("c", "next")],
      "pipes" => [%{"from" => "first", "to" => "next"}]
    }

    workflow =
      create_workflow!(%{name: "Moves", project_id: ctx.project.id, draft: draft}, opts(ctx))

    on_exit(fn -> Enum.each(EditorSessionState.tokens(), &DocumentSession.close/1) end)
    %{workflow: workflow}
  end

  defp steps(workflow) do
    id = workflow.id

    {:ok, %{document: document}} =
      EditorSessionState.tokens()
      |> Enum.map(&DocumentSession.fetch/1)
      |> Enum.find(&match?({:ok, %{resource_id: ^id}}, &1))

    for step <- Document.to_draft(document)["steps"], do: {step["group"], step["id"]}
  end

  defp person(ctx, :site_admin), do: ctx.conn

  defp person(_ctx, :master),
    do:
      ["admin:dashboard:*"]
      |> create_user_with_permissions!()
      |> then(&(build_conn_for_host() |> log_in(&1)))

  # What the browser sends for the key, read from the row it is pressed on.
  defp press(view, id, drop) do
    assert has_element?(view, "[data-tree-row='#{id}'][data-tree-type='node']")
    render_hook(view, "tree_drop", Map.merge(%{"type" => "node", "id" => id}, drop))
  end

  for who <- [:site_admin, :master] do
    test "move a step in its group, then to the group beside it, one undo each: #{who}", ctx do
      {:ok, view, _html} =
        ctx |> person(unquote(who)) |> live(Routes.builder_path(ctx.workflow.id))

      # The trigger's row is the group's first, so the first step's place is 1.
      press(view, "b", %{"parent" => "first", "index" => 1})
      assert steps(ctx.workflow) == [{"first", "b"}, {"first", "a"}, {"next", "c"}]

      press(view, "a", %{"parent" => "next", "index" => 0})
      assert steps(ctx.workflow) == [{"first", "b"}, {"next", "a"}, {"next", "c"}]

      press(view, "a", %{"parent" => "first", "index" => nil})
      assert steps(ctx.workflow) == [{"first", "b"}, {"first", "a"}, {"next", "c"}]

      render_click(view, "undo")
      assert steps(ctx.workflow) == [{"first", "b"}, {"next", "a"}, {"next", "c"}]
    end
  end
end
