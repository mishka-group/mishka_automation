# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.PipeRailTest do
  @moduledoc """
  Choosing a pipe on the workflow canvas opens its own Pipe tab in the rail, the way a step opens
  the Step tab and a group the Group tab: where it goes, its condition, a loop's cap to change,
  and Remove; the address names it (`?pipe=<id>`), so a reload opens it again.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Builder.PipeRule
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "trigger" => %{"type" => "manual"},
    "groups" => [
      %{"key" => "pause", "name" => "Pause", "x" => 40, "y" => 40},
      %{"key" => "call", "name" => "Call", "x" => 420, "y" => 40}
    ],
    "steps" => [
      %{"id" => "wait", "group" => "pause", "type" => "delay", "name" => "Wait"},
      %{
        "id" => "fetch",
        "group" => "call",
        "type" => "http",
        "name" => "Fetch",
        "settings" => %{"url" => "https://example.com"}
      }
    ],
    "pipes" => [
      %{"from" => "pause", "to" => "call"},
      %{"from" => "call", "to" => "pause", "label" => "Redo", "tone" => "loop", "max_visits" => 2}
    ],
    "metadata" => %{"placed" => true}
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("pipes@example.com")
    project = MishkaAutomation.create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      MishkaAutomation.create_workflow!(%{name: "Pipes", project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{workflow: workflow}
  end

  defp session do
    [token] =
      for token <- EditorSessionState.tokens(),
          match?({:ok, %DocumentSession{}}, DocumentSession.fetch(token)),
          do: token

    {:ok, session} = DocumentSession.fetch(token)
    session
  end

  defp edge(from, to), do: Enum.find(session().document.edges, &(&1.from == from and &1.to == to))

  defp choose(view, id) do
    view
    |> element("#pb-graph")
    |> render_hook("select", %{"type" => "edge", "id" => id})
  end

  test "choosing a pipe opens its Pipe tab, named in the address", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    plain = edge("pause", "call")

    choose(view, plain.id)

    assert has_element?(view, "[data-testid=pipe-rail]")
    assert has_element?(view, "[data-testid=pipe-rail-name]", "Pause")
    assert has_element?(view, "[data-testid=pipe-rail-name]", "Call")
    assert_patch(view) =~ "pipe=#{plain.id}"
  end

  test "an address that names a pipe opens its tab on a fresh load", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, _view, _html} = live(conn, Routes.builder_path(workflow.id))
    loop = edge("call", "pause")

    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id) <> "?pipe=#{loop.id}")

    assert has_element?(view, "[data-testid=pipe-rail]")
    assert has_element?(view, "[data-testid=group-pipe-cap]", "2")
  end

  test "a loop's cap is changed and the pipe removed from its tab, each one undo step", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    loop = edge("call", "pause")
    choose(view, loop.id)
    before = length(session().past)

    view |> element("[data-testid=pipe-rail] button[aria-label='More rounds']") |> render_click()

    assert edge("call", "pause").max_visits == 3
    assert edge("call", "pause").label == "Redo, max 3"

    view |> element("[data-testid=pipe-rail] button", "Remove") |> render_click()

    refute edge("call", "pause")
    assert length(session().past) == before + 2
  end

  describe "the pipe's rule as a line" do
    test "a line reads into the pipe's condition and back" do
      steps = ["fetch"]

      assert {:ok,
              %{"value" => "steps.fetch.output.status", "is" => "eq", "compared_with" => "200"} =
                rule} =
               PipeRule.read(~s(steps.fetch.output.status == "200"), steps)

      assert PipeRule.text(rule) == ~s(steps.fetch.output.status == "200")
      assert {:ok, %{"is" => "empty"} = empty} = PipeRule.read("input.title is empty", steps)
      assert PipeRule.text(empty) == "input.title is empty"
      assert {:ok, nil} = PipeRule.read("  ", steps)

      assert {:ok, %{"is" => "contains", "compared_with" => "ok"}} =
               PipeRule.read("input.body contains ok", steps)
    end

    test "a line that is not a rule, or reads what is not there, is a sentence" do
      assert {:error, "There is no step \"gone\" in this workflow."} =
               PipeRule.read(~s(steps.gone.output == "1"), ["fetch"])

      assert {:error, sentence} = PipeRule.read("fetch is fine", ["fetch"])
      assert sentence =~ "Write it as"
      assert {:error, _} = PipeRule.read(~s(other.x == "1"), ["fetch"])
    end

    test "typed in the Pipe tab, a rule naming a missing step is refused and a valid one saved",
         %{
           conn: conn,
           workflow: workflow
         } do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
      plain = edge("pause", "call")
      choose(view, plain.id)
      before = length(session().past)

      view
      |> form("#pipe-rule-#{plain.id}-form", %{
        "form" => %{"rule" => ~s(steps.gone.output == "1")}
      })
      |> render_change()

      assert render(view) =~ "There is no step &quot;gone&quot; in this workflow."
      assert edge("pause", "call").data["condition"] == nil

      view
      |> form("#pipe-rule-#{plain.id}-form", %{
        "form" => %{"rule" => ~s(steps.wait.output.done == "yes")}
      })
      |> render_change()

      pipe =
        session().document
        |> MishkaAutomationWeb.Builder.Document.to_draft()
        |> Map.fetch!("pipes")
        |> Enum.find(&(&1["from"] == "pause"))

      assert %{"value" => "steps.wait.output.done", "is" => "eq", "compared_with" => "yes"} =
               pipe["condition"]

      assert length(session().past) == before + 1

      assert has_element?(
               view,
               "[data-testid=pipe-rail] #group-pipe-#{plain.id}",
               "steps.wait.output.done == \"yes\""
             )
    end
  end
end
