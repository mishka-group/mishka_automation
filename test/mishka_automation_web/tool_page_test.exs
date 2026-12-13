# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ToolPageTest do
  @moduledoc """
  One tool (#35, #64): what it is, read from the operation its extension declares and its Ash
  action; four tabs in the address; what it may do alone set from its Policy cards after asking,
  with Undo; turned off after asking and on again; a locked tool kept with a person; a name no
  extension declares opening as a missing tool with no buttons. Its numbers, bars, calls and Used
  by are read from its "Use a CMS tool" steps' runs after a skeleton, and follow a new call.
  """
  # serve_localhost!/1 caches the master site for the whole node; the test's tools are a plugin on
  # a global event.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Tools
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Library.Tool
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Test.Installer
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @create "automation_test:project:create"
  @tool_lines to_string(MishkaAutomation.ToolChange)
  @destroy "automation_test:project:destroy"

  setup :serve_localhost!
  setup :automation_site

  setup %{site: site, admin: admin} do
    Installer.register!(MishkaAutomation.Test.Hooks.Tools, Operation.event())
    %{site_conn: log_in(build_conn_for_host(), admin), site: site}
  end

  test "its head and facts come from its operation and its action, each tab in the address",
       ctx do
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create))

    assert has_element?(view, "h1", @create)
    assert has_element?(view, "[data-testid=tool-risk]", "Change it can undo")
    refute has_element?(view, "[data-testid=tool-locked]")

    for {label, value} <- [
          {"Takes", "name *"},
          {"Can be undone", @destroy},
          {"Its action", "MishkaAutomation.Project.create"},
          {"Its receipt checks", "action committed"}
        ] do
      assert has_element?(view, "[data-testid=tool-facts]", label)
      assert has_element?(view, "[data-testid=tool-facts]", value)
    end

    assert has_element?(
             view,
             ~s([data-testid=tool-way-link][href="#{Routes.step_type_path("cms.tool_call")}"])
           )

    for {tab, testid} <- [
          {"calls", "tool-calls"},
          {"used", "tool-used"},
          {"policy", "tool-policy"},
          {"nope", "tool-overview"}
        ] do
      {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, tab))
      render_async(view)
      assert has_element?(view, "[data-testid=#{testid}]")
    end
  end

  test "a tool a block rule refuses says so at its head and on its Used by rows", ctx do
    workflow = workflow!(ctx, @create)
    run!(ctx, workflow)

    {:ok, _rule} =
      Ash.create(
        MishkaAutomation.BlockRule,
        %{pattern: "automation_test:*:create", why: "Not here"},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "used"))
    render_async(view)
    trust = Routes.trust_path(tab: "never")

    assert has_element?(
             view,
             ~s([data-testid=tool-blocked][href="#{trust}"]),
             "Blocked by a rule"
           )

    refute has_element?(view, "[data-testid=tool-state]", "Runs alone")
    assert has_element?(view, "[data-testid=tool-used-row]", "Blocked by a rule")
    refute has_element?(view, "[data-testid=tool-used-row]", "Runs alone")

    {:ok, other, _html} = live(ctx.site_conn, Routes.tool_path("automation_test:project:read"))
    refute has_element?(other, "[data-testid=tool-blocked]")

    {:ok, trust_page, _html} =
      view
      |> element("[data-testid=tool-blocked]")
      |> render_click()
      |> follow_redirect(ctx.site_conn, trust)

    render_async(trust_page)
    assert has_element?(trust_page, "[data-testid=trust-tab-never-panel]")

    assert has_element?(
             trust_page,
             "[data-testid=trust-rule-pattern]",
             "automation_test:*:create"
           )
  end

  test "a change nothing takes back is a permanent change, and asks first", ctx do
    tool = Tools.of("automation_test:project:update_2")
    assert {tool.risk, tool.undo, tool.default} == {:permanent, nil, :ask}
    assert Tools.of(@create).risk == :change

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(tool.name))
    assert has_element?(view, "[data-testid=tool-risk]", "Permanent change")
    refute has_element?(view, "[data-testid=tool-facts]", "Change it can undo")
  end

  test "a policy card asks, keeps the choice for the site, and Undo puts it back", ctx do
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "policy"))
    assert has_element?(view, ~s([data-testid=tool-policy-alone][aria-pressed=true]))

    view |> element("[data-testid=tool-policy-never]") |> render_click()
    assert unmarked(render(view)) =~ ~s(Set &quot;#{@create}&quot; to &quot;Never&quot;?)

    render_submit(view, "question_confirm", %{})
    assert StandIns.tool_policies(ctx.site.id) == %{@create => :never}
    assert has_element?(view, ~s([data-testid=tool-policy-never][aria-pressed=true]))

    view |> element("[data-role=gervaz-toast-undo]") |> render_click()
    # Undo is a message the toast sends to the page; the next render follows it.
    render(view)
    assert StandIns.tool_policies(ctx.site.id) == %{}
    assert has_element?(view, ~s([data-testid=tool-policy-alone][aria-pressed=true]))
  end

  test "a policy that loosens the tool needs a why, and the activity log keeps the line", ctx do
    ref = watch_telemetry([MishkaAutomation.Resources.Changes.ToolChanged.changed_event()])
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "policy"))

    view |> element("[data-testid=tool-policy-never]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => ""})
    assert StandIns.tool_policies(ctx.site.id) == %{@create => :never}
    assert_received {_event, ^ref, _, %{kind: :policy, from: "alone", to: "never"}}

    view |> element("[data-testid=tool-policy-alone]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "  "})
    assert StandIns.tool_policies(ctx.site.id) == %{@create => :never}

    render_submit(view, "question_confirm", %{"reason" => "The editors review every post"})
    assert StandIns.tool_policies(ctx.site.id) == %{@create => :alone}

    assert [looser, stricter] = activity(ctx.site.id)
    assert unmarked(looser.message) =~ "Never to Runs alone."
    assert unmarked(looser.message) =~ "Why: The editors review every post"
    assert looser.link == Routes.tool_path(@create)
    assert {looser.severity, stricter.severity} == {:warn, :info}
    assert activity(create_site!().id) == []

    assert {:error, %Ash.Error.Invalid{}} =
             MishkaAutomation.change_tool(
               %{
                 tool: @create,
                 kind: :policy,
                 to: "alone",
                 subject: @create |> Tools.of() |> Map.from_struct() |> Map.put(:policy, :never)
               },
               actor: ctx.admin,
               tenant: ctx.site.id
             )
  end

  test "the setting and its line are kept together: a line that cannot be written keeps no setting",
       ctx do
    Ecto.Adapters.SQL.query!(
      MishkaAutomation.Repo,
      "ALTER TABLE mishka_automation_tool_changes RENAME TO mishka_automation_tool_changes_gone"
    )

    subject = @create |> Tools.of() |> Map.from_struct() |> Map.put(:policy, :alone)

    assert {:error, _error} =
             MishkaAutomation.change_tool(%{tool: @create, kind: :off, subject: subject},
               actor: ctx.admin,
               tenant: ctx.site.id
             )

    refute MapSet.member?(StandIns.tools_off(ctx.site.id), @create)
    assert StandIns.own_tool_off(ctx.site.id, @create) == nil
  end

  test "a policy set in another tab shows here at once, one read for the burst", ctx do
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "policy"))
    ref = watch_telemetry([LivePage.settled_event()])

    {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :ask)
    {:ok, _set} = StandIns.set_tool(ctx.admin, ctx.site.id, Tools.of(@create), false)

    assert_receive {_event, ^ref, %{reads: 1}, %{page: Tool}}
    assert has_element?(view, ~s([data-testid=tool-policy-ask][aria-pressed=true]))
    assert has_element?(view, "[data-testid=tool-state]", "Turned off")
  end

  test "turning it off asks, says so on the page, and Turn it on brings it back", ctx do
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create))

    view |> element("[data-testid=tool-switch]") |> render_click()
    render_submit(view, "question_confirm", %{})

    assert MapSet.member?(StandIns.tools_off(ctx.site.id), @create)
    assert has_element?(view, "[data-testid=tool-band]")
    assert has_element?(view, "[data-testid=tool-state]", words("Turned off"))

    view |> element("[data-testid=tool-band-on]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => ""})
    assert MapSet.member?(StandIns.tools_off(ctx.site.id), @create)

    render_submit(view, "question_confirm", %{"reason" => "Fixed the mail template"})
    refute MapSet.member?(StandIns.tools_off(ctx.site.id), @create)
    refute has_element?(view, "[data-testid=tool-band]")

    assert [on, off] = activity(ctx.site.id)
    assert {on.action, off.action} == {:tool_on, :tool_off}
    assert unmarked(on.message) =~ "Why: Fixed the mail template"
    assert on.severity == :warn

    other = create_site!()
    assert StandIns.tools_off(other.id) == MapSet.new()
  end

  test "a locked tool says so and its policy stays Never", ctx do
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@destroy, "policy"))

    assert has_element?(view, "[data-testid=tool-locked]")
    assert has_element?(view, "[data-testid=tool-risk]", "Always a person")

    for choice <- ~w(alone ask),
        do: assert(has_element?(view, ~s([data-testid=tool-policy-#{choice}][disabled])))

    refute has_element?(view, "[data-testid=tool-policy-never][disabled]")

    render_click(view, "policy", %{"policy" => "alone"})
    assert render(view) =~ "This tool is locked to &quot;Never&quot;."
    assert StandIns.tool_policies(ctx.site.id) == %{}
  end

  defp workflow!(ctx, tool) do
    draft = %{
      "meta" => %{"name" => "Makes projects"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "use",
          "group" => "g",
          "type" => "cms.tool_call",
          "name" => "Make one",
          "retry" => %{"max_attempts" => 1},
          "settings" => %{"tool" => tool, "args" => %{"name" => "{{input.name}}"}}
        }
      ]
    }

    published_workflow!(
      %{project_id: ctx.project.id, name: "Makes projects", draft: draft},
      actor: ctx.admin,
      tenant: ctx.site.id
    )
  end

  defp run!(ctx, workflow) do
    start_run!(%{workflow_id: workflow.id, input: %{"name" => "From a run"}},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    drain()
  end

  test "its numbers, bars, calls and Used by are read from its steps' runs, after a skeleton",
       ctx do
    {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :alone)
    workflow = workflow!(ctx, @create)
    run!(ctx, workflow)

    {:ok, view, html} = live(ctx.site_conn, Routes.tool_path(@create))
    assert unmarked(html) =~ "tool-use-read-loading"
    render_async(view)

    assert unmarked(tile(view, "used")) =~ "1 workflow"
    assert unmarked(tile(view, "calls")) =~ "1"
    assert unmarked(tile(view, "calls")) =~ "usually answered in"
    assert unmarked(tile(view, "refused")) =~ "0"
    refute has_element?(view, "[data-testid=tool-stat-calls-sample]")
    assert bars(view) |> Enum.sum() == 1
    assert has_element?(view, "[data-testid=tool-ways]", words("in 1 workflow"))

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "used"))
    render_async(view)
    assert has_element?(view, "[data-testid=tool-used-row]", words("Make one"))

    assert has_element?(
             view,
             ~s([data-testid=tool-used-workflow][href="#{Routes.workflow_path(workflow.id)}"])
           )

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "calls"))
    render_async(view)
    assert has_element?(view, "[data-testid=tool-call-line]", words("Answered"))
    assert has_element?(view, "[data-testid=tool-call-line]", words("Makes projects"))

    [id] = lines(view)
    render_click(view, "call", %{"id" => id})
    assert has_element?(view, "[data-testid=tool-call]", words(@create))
    assert has_element?(view, "[data-testid=tool-call-run]")

    for part <- ["tool-call-sent", "tool-call-back"] do
      [class] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=#{part}]")
        |> LazyHTML.attribute("class")

      classes = String.split(class)
      assert "whitespace-pre-wrap" in classes
      refute "overflow-x-auto" in classes
    end

    {:ok, other, _html} = live(ctx.site_conn, Routes.tool_path("automation_test:project:read"))
    render_async(other)
    assert unmarked(tile(other, "calls")) =~ "nobody called it today"
    assert unmarked(tile(other, "used")) =~ "0 workflows"
  end

  test "a call made while the page is open shows at once, one read for the burst", ctx do
    {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :alone)
    workflow = workflow!(ctx, @create)
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "calls"))
    render_async(view)
    assert lines(view) == []

    ref = watch_telemetry([LivePage.settled_event()])
    run!(ctx, workflow)
    assert_receive {_event, ^ref, %{reads: 1}, %{page: Tool}}
    render_async(view)

    assert [_one] = lines(view)
    assert tile(view, "calls") =~ "1"
  end

  test "a tool that may never be called counts each call refused", ctx do
    workflow = workflow!(ctx, @destroy)
    run!(ctx, workflow)

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@destroy))
    render_async(view)
    assert tile(view, "calls") =~ "it may never be called"
    assert tile(view, "refused") =~ "1"

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@destroy, "calls"))
    render_async(view)
    assert has_element?(view, "[data-testid=tool-call-line]", "Refused")
    refute has_element?(view, "[data-testid=tool-call-line]", "Answered")
  end

  test "a call of another day says its day, one of today only its time", ctx do
    workflow = workflow!(ctx, @destroy)
    run!(ctx, workflow)
    run!(ctx, workflow)
    then = DateTime.add(DateTime.utc_now(), -3, :day)

    MishkaAutomation.Repo.query!(
      """
      UPDATE mishka_automation_step_runs SET inserted_at = $1
      WHERE id = (SELECT id FROM mishka_automation_step_runs WHERE site_id = $2 AND tool = $3
                  ORDER BY inserted_at LIMIT 1)
      """,
      [then, Ecto.UUID.dump!(ctx.site.id), @destroy]
    )

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@destroy, "calls"))
    render_async(view)

    assert [today, older] =
             view
             |> render()
             |> LazyHTML.from_fragment()
             |> LazyHTML.query("[data-testid=tool-call-at]")
             |> Enum.map(&String.trim(LazyHTML.text(&1)))

    assert {String.length(today), String.contains?(today, " ")} == {8, false}
    assert older == Calendar.strftime(then, "%-d %b, %H:%M:%S")
  end

  defp lines(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=tool-call-line]")
    |> LazyHTML.attribute("phx-value-id")
  end

  defp bars(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=tool-bar]")
    |> LazyHTML.attribute("data-count")
    |> Enum.map(&String.to_integer/1)
  end

  defp tile(view, name) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=tool-stat-#{name}]")
    |> LazyHTML.text()
  end

  test "a name no extension declares opens as a missing tool, with no buttons", ctx do
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path("nobody:thing:do"))

    assert has_element?(view, "[data-testid=tool-state]", "Not installed")
    assert has_element?(view, "[data-testid=tool-band]")

    for testid <- ~w(tool-try tool-change-policy tool-switch),
        do: refute(has_element?(view, "[data-testid=#{testid}]"))
  end

  test "a person without the settings area reads it and is refused a change", ctx do
    conn =
      narrow_conn(ctx.site, [
        "admin:dashboard:automation:library",
        "admin:dashboard:automation:workflow"
      ])

    {:ok, view, _html} = live(conn, Routes.tool_path(@create, "policy"))

    view |> element("[data-testid=tool-policy-ask]") |> render_click()
    render_submit(view, "question_confirm", %{})

    assert render(view) =~ "It needs the Automation settings area."
    assert StandIns.tool_policies(ctx.site.id) == %{}
  end

  test "Try it opens the hub's Try it with the tool picked", ctx do
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create))

    view |> element("[data-testid=tool-try]") |> render_click()
    assert_redirect(view, Routes.hub_path(try: @create))
  end

  defp activity(site_id),
    do: MishkaCmsCore.Activity.Query.page(%{site_id: site_id, limit: 20, resource: @tool_lines})
end
