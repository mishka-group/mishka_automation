# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.WorkflowKindTest do
  @moduledoc """
  The workflow builder as an editor kind: the options the builder reads from it, and the
  Workflow tab its rail shows while nothing is chosen.
  """
  use MishkaAutomation.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias MishkaAutomationWeb.Builder.{WorkflowKind, WorkflowRail}
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsCore.Builder.Kind.Info
  alias MishkaCmsCore.Runtime.States.SettingsState

  test "the kind reads its JSON code, its Layers tab, its zoom and its rail's icons" do
    assert Info.editor_code!(WorkflowKind) |> Enum.sort() == [language: "json", write: true]
    assert Info.tree?(WorkflowKind)
    assert Keyword.take(Info.graph_zoom!(WorkflowKind), [:min, :max]) == [min: 10, max: 150]
    tabs = Info.rail(WorkflowKind)
    assert Enum.map(tabs, & &1.name) == [:workflow, :step, :group, :pipe]
    assert Enum.all?(tabs, &is_binary(&1.icon))
    assert [nil, :node, :container, :edge] = Enum.map(tabs, & &1.selection)

    assert Enum.map(Info.toolbar(WorkflowKind), & &1.name) ==
             [:add_group, :add_pipe, :add_loop, :tidy, :latest_run]

    icons = Enum.map(Info.toolbar(WorkflowKind), & &1.icon)
    assert Enum.all?(icons, &MishkaCmsBuilderWeb.Live.Panels.known_icon/1)
    assert icons == Enum.uniq(icons)
  end

  test "the kind names its parts in workflow words and draws the run log at the canvas's foot" do
    words = Info.graph_words!(WorkflowKind)
    assert {words[:node], words[:container], words[:edge]} == {"step", "group", "pipe"}
    assert Info.chrome_footer(WorkflowKind) == {:ok, {MishkaAutomationWeb.Builder.RunLog, :foot}}
  end

  test "the top bar: the title renames, the level is a tinted chip, the button has three looks" do
    assert [%{name: :rename}] = Info.topbar_at(WorkflowKind, :title)

    assert [%{name: :level, tone: {MishkaAutomationWeb.Builder.Live, :level_tone}}] =
             Info.topbar_at(WorkflowKind, :status)

    assert Info.topbar_at(WorkflowKind, :bar) == []

    assert Info.stage_state(WorkflowKind) ==
             {:ok, {MishkaAutomationWeb.Builder.Live, :stage_state}}
  end

  test "the graph flows down, so Tidy up lays it out in rows and a branch leaves a group's foot" do
    assert Info.graph_direction!(WorkflowKind) == :down
  end

  test "pipes are 3 px with ringed ends and tinted badges; the panels open as the page editor's" do
    assert Info.graph_edge!(WorkflowKind)[:width] == 3
    assert Info.graph_edge!(WorkflowKind)[:ends] == :dots

    tones = Info.edge_tones(WorkflowKind)

    assert tones |> Map.keys() |> Enum.filter(&is_atom/1) |> Enum.sort() == [
             :loop,
             :no,
             :ok,
             :plain
           ]

    assert tones |> Map.keys() |> Enum.filter(&is_binary/1) |> Enum.sort() ==
             ~w(blue pink purple teal)

    assert tones.no == %{
             line: "var(--pb-danger-solid-2)",
             fill: "var(--pb-danger-soft)",
             border: "var(--pb-danger-line)",
             ink: "var(--pb-danger)"
           }

    assert Enum.all?(tones, fn {_tone, colours} -> colours.fill != "#ffffff" end)

    assert Info.chrome_left_width!(WorkflowKind) == 320
    assert {:ok, note} = Info.chrome_assistant_note(WorkflowKind)
    assert note =~ "workflow"
  end

  test "its Audit is the builder's template mounted with Automation's Audit adapter, which takes the builder's pieces" do
    assert Info.audit_ui_adapter(WorkflowKind) == {:ok, MishkaAutomationWeb.UIAdapter.Audit}
    assert Info.audit_template(WorkflowKind) == :error

    assert MishkaGervaz.Behaviours.UIAdapter.pieces(MishkaAutomationWeb.UIAdapter.Audit) ==
             MishkaGervaz.Behaviours.UIAdapter.pieces(MishkaCmsBuilderWeb.UIAdapters.Audit)
  end

  defp session(run_limit, settings \\ %{"cron" => "0 9 * * 1"}) do
    trigger = %{
      id: "trigger",
      container: "start",
      type: "trigger",
      label: "Schedule",
      data: %{
        "trigger" => %{"type" => "schedule", "settings" => settings},
        "max_run_seconds" => run_limit
      }
    }

    {:ok, graph} =
      Graph.builder(%{
        containers: [%{id: "start", label: "Start", x: 40, y: 40}],
        nodes: [trigger, %{id: "wait", container: "start", type: "delay", label: "Wait"}],
        edges: []
      })

    %{document: graph, token: "t", resource_id: nil, meta: %{site_id: nil}, site_id: nil}
  end

  test "with nothing chosen the rail says how the workflow starts and how long a run may take" do
    html = render_component(WorkflowRail, id: "workflow-rail", session: session(7200))

    assert html =~ ~s(data-testid="workflow-rail-trigger")
    assert html =~ "Schedule"
    assert html =~ "2 hours"
    assert html =~ "1 group"
    assert html =~ "1 step"
    assert length(Regex.scan(~r/data-testid="workflow-rail-hint"/, html)) == 2
  end

  test "the trigger's row offers Edit once it is set up, Set it up before" do
    action = fn session ->
      WorkflowRail
      |> render_component(id: "workflow-rail", session: session)
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=workflow-rail-trigger-action]")
      |> LazyHTML.text()
      |> String.trim()
    end

    assert action.(session(nil)) == "Edit"
    assert action.(session(nil, %{})) == "Set it up"
  end

  test "a workflow with no limit of its own shows the site's" do
    html = render_component(WorkflowRail, id: "workflow-rail", session: session(nil))
    assert html =~ "limit. Give this workflow its own"
  end

  test "a site's shorter limit is what the rail shows, with why, and only when it caps" do
    site = create_site!()
    key = MishkaAutomation.Settings.Defaults.setting_keys().max_seconds
    :ok = SettingsState.put(site.id, key, %{"value" => 3600})
    on_exit(fn -> SettingsState.delete(site.id, key) end)

    rail = fn own ->
      session = %{session(own) | site_id: site.id, meta: %{site_id: site.id}}

      WorkflowRail
      |> render_component(id: "workflow-rail", session: session)
      |> LazyHTML.from_fragment()
    end

    text = fn html, testid ->
      html |> LazyHTML.query("[data-testid=#{testid}]") |> LazyHTML.text() |> String.trim()
    end

    note = "Your site stops runs after 1 hour, so runs end then."

    for own <- [86_400, 0] do
      html = rail.(own)
      assert unmarked(text.(html, "workflow-rail-limit")) == "1 hour"
      assert unmarked(text.(html, "workflow-rail-limit-note")) =~ note
    end

    html = rail.(600)
    assert unmarked(text.(html, "workflow-rail-limit")) == "600 seconds"
    refute unmarked(text.(html, "workflow-rail-limit-note")) =~ "Your site stops runs"

    html = rail.(nil)
    assert unmarked(text.(html, "workflow-rail-limit")) == "1 hour"

    assert unmarked(text.(html, "workflow-rail-limit-note")) =~
             "limit. Give this workflow its own"
  end
end
