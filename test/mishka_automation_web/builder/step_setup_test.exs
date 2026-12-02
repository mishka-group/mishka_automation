# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.StepSetupTest do
  @moduledoc """
  A step added from the library is set up in the Step tab's Setup, saved as it is typed: after a
  reload the draft holds the settings, the form shows them, and the step's line on the canvas says
  it is set up, for every step type with settings to fill.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "trigger" => %{"type" => "manual"},
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => []
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("automation@example.com")
    project = MishkaAutomation.create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      MishkaAutomation.create_workflow!(%{name: "Walk", project_id: project.id, draft: @draft},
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

  defp step_line(view, id) do
    view
    |> element("[data-testid=automation-step][data-step='#{id}']")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
  end

  defp saved_step(workflow, id) do
    {:ok, saved} =
      Ash.get(MishkaAutomation.Workflow, workflow.id, action: :read_any, authorize?: false)

    Enum.find(saved.draft["steps"], &(&1["id"] == id))
  end

  for {type, typed, saved} <- [
        {"delay", %{"seconds" => "5"}, %{"seconds" => 5}},
        {"http", %{"url" => "https://example.com"}, %{"url" => "https://example.com"}}
      ] do
    test "a new #{type} step keeps its Setup after a reload, and its line says so", %{
      conn: conn,
      workflow: workflow
    } do
      type = unquote(type)
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

      view
      |> element("#pb-graph")
      |> render_hook("graph_drop", %{"entry" => "steps:" <> type, "container" => "main"})

      assert step_line(view, type) =~ "not set up yet"

      view
      |> element("#pb-graph-node-#{type}")
      |> render_click()

      view
      |> form("#step-setup-#{type}-form", %{
        "form" => %{"settings" => unquote(Macro.escape(typed))}
      })
      |> render_change()

      refute step_line(view, type) =~ "not set up yet"

      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: type))

      assert saved_step(workflow, type)["settings"]
             |> Map.take(Map.keys(unquote(Macro.escape(saved)))) ==
               unquote(Macro.escape(saved))

      for {key, value} <- unquote(Macro.escape(saved)) do
        assert view
               |> has_element?(
                 "#step-setup-#{type}-form [name='form[settings][#{key}]'][value='#{value}']"
               )
      end

      line = step_line(view, type)
      refute line =~ "not set up yet"
      assert line =~ type
    end
  end

  test "a Join step is set up with the group rail's choices and numbers, never the engine's maps",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    view
    |> element("#pb-graph")
    |> render_hook("graph_drop", %{"entry" => "steps:join", "container" => "main"})

    view |> element("#pb-graph-node-join") |> render_click()

    form = "#step-setup-join-form"
    assert has_element?(view, "#{form} select[name='form[settings][join]'] option[value=count]")

    assert has_element?(
             view,
             "#{form} select[name='form[settings][on_failure]'] option[value=continue]"
           )

    for map <- ~w(retry join_options failure_options lane),
        do: refute(has_element?(view, "#{form} [name='form[settings][#{map}]']"))

    view
    |> form(form, %{"form" => %{"settings" => %{"join" => "count", "count" => "2"}}})
    |> render_change()

    {:ok, _view, _html} = live(conn, Routes.builder_path(workflow.id, step: "join"))
    assert %{"join" => "count", "count" => 2} = saved_step(workflow, "join")["settings"]
  end
end
