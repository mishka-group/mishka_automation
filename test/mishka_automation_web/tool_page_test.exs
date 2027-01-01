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

  require Ash.Query

  alias MishkaAutomation.HubCall
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Tools.Use
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Library.Tool
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Test.Installer
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @create "automation_test:project:create"
  @tool_lines to_string(MishkaAutomation.ToolChange)
  @destroy "automation_test:project:destroy"
  @locked "runtime:redirect:permanent_destroy"
  @read "automation_test:project:read"

  setup :serve_localhost!
  setup :automation_site

  setup %{site: site, admin: admin} do
    Installer.register!(MishkaAutomation.Test.Hooks.Tools, Operation.event())
    %{site_conn: log_in(build_conn_for_host(), admin), site: site}
  end

  test "its head and facts come from its operation and its action, each tab in the address",
       ctx do
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create))

    assert has_element?(view, "h1", words(Tools.name_of(@create)))
    refute has_element?(view, "h1", @create)
    assert has_element?(view, "[data-testid=tool-name]", @create)
    assert has_element?(view, "[data-testid=tool-risk]", "Change it can undo")
    refute has_element?(view, "[data-testid=tool-locked]")

    for {label, value} <- [
          {"Takes", "Name · needed"},
          {"Can be undone", Tools.name_of(@destroy)},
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

  test "Takes says what a call needs, as Try it asks for it: a record's id, not its fields",
       ctx do
    for name <- ["automation_test:project:publish", @destroy] do
      {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(name))
      assert has_element?(view, "[data-testid=tool-input]", "ID · needed")
      refute has_element?(view, "[data-testid=tool-input]", "Name")
    end
  end

  test "a call that asked a person says so in its result and beside it, its card gone or not",
       ctx do
    seeded = %{site_id: ctx.site.id, group: "all", tool: @create, outcome: :asked}
    call = Ash.Seed.seed!(HubCall, seeded)

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "calls"))
    render_async(view)
    view |> element("[data-testid=tool-call-line][phx-value-id='#{call.id}']") |> render_click()

    drawer =
      view
      |> element("[data-testid=tool-call]")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> unmarked()

    assert drawer =~ ~r/Result\s*Asked a person/
    assert drawer =~ ~r/Asked a person\s*Yes/
  end

  test "a call that asked a person and was refused is under both filters, as its drawer says",
       ctx do
    seeded = %{site_id: ctx.site.id, group: "all", tool: @create}
    asked = Ash.Seed.seed!(HubCall, Map.merge(seeded, %{outcome: :refused, asked_first: true}))
    alone = Ash.Seed.seed!(HubCall, Map.merge(seeded, %{outcome: :refused}))

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "calls"))
    render_async(view)

    press =
      &(view
        |> element("[data-testid=tool-calls-filter] [phx-value-filter=#{&1}]")
        |> render_click())

    assert unmarked(press.("asked")) =~ ~r/Asked a person\s*(<[^>]*>\s*)*1\D/
    assert lines(view) == [asked.id]
    press.("refused")
    assert Enum.sort(lines(view)) == Enum.sort([asked.id, alone.id])
    press.("waits")
    assert lines(view) == []
    assert has_element?(view, "[data-testid=tool-calls-empty]", "No call of this kind")
  end

  test "Needs names each permission once with its keys small, Takes each input in words", ctx do
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path("knowledge.search"))
    facts = view |> element("[data-testid=tool-facts]") |> render() |> LazyHTML.from_fragment()
    needs = for need <- LazyHTML.query(facts, "[data-testid=tool-need]"), do: LazyHTML.text(need)

    assert Enum.any?(needs, &(&1 =~ "Approve and share notes"))
    assert Enum.any?(needs, &(&1 =~ "admin:dashboard:automation:knowledge:share"))
    assert needs == Enum.uniq(needs)
    refute LazyHTML.text(facts) =~ "automation, knowledge"
    assert has_element?(view, "[data-testid=tool-input] code", "query")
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

    assert unmarked(render(view)) =~
             ~s(Set &quot;#{Tools.name_of(@create)}&quot; to &quot;Never&quot;?)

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

  test "a choice made here can be taken back: the tool follows every site's default again", ctx do
    tool = Tools.of(@create)
    own = "[data-testid=tool-policy-own]"
    master = create_admin("m#{System.unique_integer([:positive])}@example.com")

    # The settings cache holds every site's row; the sandbox does not roll it back.
    on_exit(fn -> SettingsState.delete(nil, "automation.tools.policy") end)

    {:ok, _set} = StandIns.set_tool_policy(master, nil, tool, :ask)
    other = create_site!()
    {:ok, _set} = StandIns.set_tool_policy(master, other.id, tool, :never)

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "policy"))
    refute has_element?(view, own)

    # Asks first for every site, Never here: taking Never back gives more freedom, so it asks why.
    {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, tool, :never)
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "policy"))
    assert has_element?(view, own, words(~s(follows every site's default, "Asks first")))

    view |> element("[data-testid=tool-policy-follow]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => " "})
    assert StandIns.own_tool_policy(ctx.site.id, @create) == :never

    subject = tool |> Map.from_struct() |> Map.put(:policy, :never)

    assert {:error, %Ash.Error.Invalid{}} =
             MishkaAutomation.change_tool(
               %{tool: @create, kind: :policy, to: nil, subject: subject},
               actor: ctx.admin,
               tenant: ctx.site.id
             )

    render_submit(view, "question_confirm", %{"reason" => "The rules ask already"})
    assert StandIns.own_tool_policy(ctx.site.id, @create) == nil
    assert StandIns.own_tool_policy(other.id, @create) == :never
    assert has_element?(view, ~s([data-testid=tool-policy-ask][aria-pressed=true]))
    refute has_element?(view, own)
    assert unmarked(render(view)) =~ "has no choice of its own on this site now"

    view |> element("[data-role=gervaz-toast-undo]") |> render_click()
    render(view)
    assert StandIns.own_tool_policy(ctx.site.id, @create) == :never
    assert has_element?(view, own)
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

  test "a tool that asks although its own step runs alone says why at its levels", ctx do
    beside = "asks nobody: a person placed it"

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path("knowledge.save", "policy"))
    assert unmarked(render(view)) =~ beside

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "policy"))
    refute unmarked(render(view)) =~ beside
  end

  test "what a tool that asks by its own default does alone stands on its page and its row, until the site chooses",
       ctx do
    beside = "Runs alone for a note in the person's own notebook"
    row = "[data-testid=library-tool-asks-when]"

    said = fn ->
      {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path("knowledge.save", "policy"))
      {:ok, library, _html} = live(ctx.site_conn, Routes.library_path(q: "knowledge.save"))
      render_async(library)
      {has_element?(view, "[data-testid=tool-rules]", beside), has_element?(library, row, beside)}
    end

    assert said.() == {true, true}

    {:ok, _set} =
      StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of("knowledge.save"), :ask)

    assert said.() == {false, false}
  end

  test "turning it off asks, says so on the page, and Turn it on brings it back", ctx do
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create))

    view |> element("[data-testid=tool-switch]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => ""})
    refute MapSet.member?(StandIns.tools_off(ctx.site.id), @create)

    render_submit(view, "question_confirm", %{"reason" => "It sent two mails"})

    assert MapSet.member?(StandIns.tools_off(ctx.site.id), @create)
    assert has_element?(view, "[data-testid=tool-band]")
    assert has_element?(view, "[data-testid=tool-state]", words("Turned off"))
    assert has_element?(view, "#gervaz-toasts", words("is off on"))

    view |> element("[data-testid=tool-band-on]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => ""})
    assert MapSet.member?(StandIns.tools_off(ctx.site.id), @create)

    render_submit(view, "question_confirm", %{"reason" => "Fixed the mail template"})
    refute MapSet.member?(StandIns.tools_off(ctx.site.id), @create)
    refute has_element?(view, "[data-testid=tool-band]")

    # The Undo of "is off" would do nothing now, so its toast went.
    assert has_element?(view, "#gervaz-toasts", words("is on again."))
    refute has_element?(view, "#gervaz-toasts", words("is off on"))

    assert [on, off] = activity(ctx.site.id)
    assert {on.action, off.action} == {:tool_on, :tool_off}
    assert unmarked(on.message) =~ "Why: Fixed the mail template"
    assert on.severity == :warn

    other = create_site!()
    assert StandIns.tools_off(other.id) == MapSet.new()
  end

  test "a locked tool says so and its policy stays Never", ctx do
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@locked, "policy"))

    assert has_element?(view, "[data-testid=tool-locked]")
    assert has_element?(view, "[data-testid=tool-risk]", "Always a person")

    for choice <- ~w(alone ask),
        do: assert(has_element?(view, ~s([data-testid=tool-policy-#{choice}][disabled])))

    refute has_element?(view, "[data-testid=tool-policy-never][disabled]")

    render_click(view, "policy", %{"policy" => "alone"})
    assert render(view) =~ "This tool is locked to &quot;Never&quot;."
    assert StandIns.tool_policies(ctx.site.id) == %{}
  end

  defp never!(ctx, name),
    do: {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(name), :never)

  defp args(@read), do: %{}
  defp args(_tool), do: %{"name" => "{{input.name}}"}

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
          "settings" => %{"tool" => tool, "args" => args(tool)}
        }
      ]
    }

    published_workflow!(
      %{project_id: ctx.project.id, name: "Makes projects", draft: draft},
      actor: ctx.admin,
      tenant: ctx.site.id
    )
    |> at_level!(4)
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
    refute unmarked(html) =~ ~r/0 (workflows|AI steps)/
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

  test "its numbers count the agents' calls through the MCP hub with its steps', a step's own hub call once",
       ctx do
    {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :alone)
    run!(ctx, workflow!(ctx, @create))
    [step_run] = Ash.read!(MishkaAutomation.StepRun, tenant: ctx.site.id, authorize?: false)

    for {outcome, ms, run_id, tool_step} <- [
          {:ok, 120, nil, false},
          {:refused, nil, nil, false},
          {:ok, 90, step_run.run_id, true}
        ] do
      Ash.Seed.seed!(HubCall, %{
        site_id: ctx.site.id,
        group: "all",
        tool: @create,
        outcome: outcome,
        ms: ms,
        run_id: run_id,
        tool_step: tool_step
      })
    end

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create))
    render_async(view)

    assert unmarked(tile(view, "calls")) =~ ~r/Calls today\s*3\D/
    assert unmarked(tile(view, "refused")) =~ ~r/Refused\s*1\D/
    assert bars(view) |> Enum.sum() == 3

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "calls"))
    render_async(view)
    assert [_one, _two, _three] = lines(view)
  end

  test "an agent step that names it is in Used by, in the AI steps and in Turn it off, and its call links its run",
       ctx do
    workflow = workflow!(ctx, @read)
    run!(ctx, workflow)
    [step_run] = Ash.read!(MishkaAutomation.StepRun, tenant: ctx.site.id, authorize?: false)

    step = %{
      "id" => "ask",
      "group" => "g",
      "type" => "ai.agent",
      "name" => "Answer mail",
      "settings" => %{"prompt" => "x", "tools" => [@create]}
    }

    create_workflow!(
      %{
        project_id: ctx.project.id,
        name: "Agent desk",
        draft: %{"groups" => [%{"key" => "g", "name" => "g"}], "steps" => [step]}
      },
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    Ash.Seed.seed!(HubCall, %{
      site_id: ctx.site.id,
      group: "all",
      tool: @create,
      outcome: :ok,
      ms: 40,
      run_id: step_run.run_id,
      asked_first: true
    })

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create))
    render_async(view)
    assert unmarked(tile(view, "used")) =~ "1 workflow"
    assert unmarked(tile(view, "calls")) =~ ~r/Calls today\s*1\D/
    assert unmarked(tile(view, "asked")) =~ ~r/1\D/
    ways = view |> element("[data-testid=tool-ways]") |> render() |> unmarked()
    assert ways =~ "step, in 0 workflows"
    assert ways =~ "1 AI step and"

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "used"))
    render_async(view)
    assert has_element?(view, "[data-testid=tool-used-row]", words("Answer mail"))

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "calls"))
    render_async(view)
    [id] = lines(view)
    assert has_element?(view, "[data-testid=tool-call-line]", words("Makes projects"))
    render_click(view, "call", %{"id" => id})

    assert has_element?(
             view,
             ~s([data-testid=tool-call-run][href="#{Routes.run_path(step_run.run_id)}"])
           )
  end

  test "Used by names the agents that called it through the hub in 30 days, as the Library row counts them",
       ctx do
    desk = agent!(ctx, "Desk agent")
    coder = agent!(ctx, "Coder")
    old = DateTime.add(DateTime.utc_now(), -(Use.agent_days() + 1), :day)

    for {client, at} <- [{desk, nil}, {desk, nil}, {coder, nil}, {agent!(ctx, "Gone quiet"), old}] do
      Ash.Seed.seed!(
        HubCall,
        %{site_id: ctx.site.id, group: "all", tool: @read, outcome: :ok, client_id: client.id}
        |> then(&if(at, do: Map.put(&1, :inserted_at, at), else: &1))
      )
    end

    assert %{@read => %{agents: 2, workflows: 0}} = Use.library([@read], ctx.site.id)

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@read, "used"))
    render_async(view)

    assert unmarked(tile(view, "used")) =~ "2 agents"
    assert has_element?(view, "[data-testid=record-tabs-used-count]", "2")
    refute has_element?(view, "[data-testid=tool-used-empty]")
    refute view |> element("[data-testid=tool-used]") |> render() =~ "There it"

    assert [first, second] =
             view
             |> render()
             |> LazyHTML.from_fragment()
             |> LazyHTML.query("[data-testid=tool-used-agent]")
             |> Enum.map(&unmarked(LazyHTML.text(&1)))

    assert first =~ "Desk agent"
    assert first =~ "2"
    assert second =~ "Coder"
    refute render(view) =~ "Gone quiet"

    assert has_element?(
             view,
             ~s([data-testid=tool-used-agent-name][href="#{Routes.hub_client_path(desk.id)}"])
           )

    view |> element("[data-testid=tool-switch]") |> render_click()
    assert unmarked(render(view)) =~ "Used by 2 agents"

    # With a workflow too, the tile's one line holds the workflows and its note the agents.
    workflow = workflow!(ctx, @read)
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@read, "used"))
    render_async(view)
    assert has_element?(view, "[data-testid=tool-used-row]", words(workflow.name))
    assert unmarked(tile(view, "used")) =~ ~r/Used by\s*1 workflow\s*and 2 agents in 30 days/

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "used"))
    render_async(view)
    assert has_element?(view, "[data-testid=tool-used-empty]", "Nothing uses it yet")
    refute has_element?(view, "[data-testid=tool-used-agent]")
  end

  test "Used by lists the bots that may call it; who may not read bots is told how many", ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    bot =
      &MishkaAutomation.make_bot!(
        %{name: &1, job: "Answers from the notes.", tools: ["knowledge.search"]},
        opts
      )

    desk = bot.("Desk bot")
    ended = bot.("Old bot")
    ended |> Ash.Changeset.for_update(:archive, %{archive_note: "Done"}, opts) |> Ash.update!()

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path("knowledge.search", "used"))
    render_async(view)

    assert has_element?(
             view,
             ~s([data-testid=tool-used-bot] a[href="#{Routes.bot_path(desk.id)}"]),
             "Desk bot"
           )

    refute has_element?(view, "[data-testid=tool-used-bot]", "Old bot")
    refute has_element?(view, "[data-testid=tool-used-empty]")
    refute has_element?(view, "[data-testid=tool-used]", "once they exist")

    reader =
      create_user_with_permissions!(["admin:dashboard:automation:library"], site_id: ctx.site.id)

    {:ok, view, _html} =
      build_conn_for_host()
      |> log_in(reader)
      |> live(Routes.tool_path("knowledge.search", "used"))

    render_async(view)
    refute has_element?(view, "[data-testid=tool-used-bot]")
    assert has_element?(view, "[data-testid=tool-used-bots-count]", words("1 bot may call it."))
    refute has_element?(view, "[data-testid=tool-used-empty]")
  end

  describe "a master on All sites" do
    setup ctx do
      other = automation_site(%{})
      for at <- [ctx, other], do: run!(at, workflow!(at, @create))
      master = create_user_with_permissions!(["admin:dashboard:*"])
      %{other: other, master_conn: log_in(build_conn_for_host(), master)}
    end

    defp opened(conn, tab, query \\ "") do
      {:ok, view, _html} = live(conn, Routes.tool_path(@create, tab) <> query)
      settled(view)
    end

    defp sites_of(view, row),
      do:
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=#{row}] [data-testid=tool-row-site]")
        |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
        |> Enum.sort()

    test "sees who uses it and its calls on every site, each row with its site", ctx do
      names = Enum.sort([ctx.site.name, ctx.other.site.name])
      view = opened(ctx.master_conn, "used")

      assert unmarked(tile(view, "used")) =~ ~r/Used by\s*2 workflows/
      assert sites_of(view, "tool-used-row") == names

      view |> element("[data-testid=tool-switch]") |> render_click()
      assert unmarked(render(view)) =~ "Used by 2 workflows"

      calls = opened(ctx.master_conn, "calls")
      assert calls |> render() |> sites_in(names) == names
    end

    test "keeps the page to one site with its Site filter, and back", ctx do
      view = opened(ctx.master_conn, "used")

      view
      |> with_target("#tool-site")
      |> render_click("relation_select", %{"id" => ctx.other.site.id})

      {path, _flash} = assert_redirect(view)
      one = opened_at(ctx.master_conn, path)
      assert unmarked(tile(one, "used")) =~ ~r/Used by\s*1 workflow\b/

      one |> with_target("#tool-site") |> render_click("relation_select", %{"id" => "all"})
      {path, _flash} = assert_redirect(one)
      assert path == Routes.tool_path(@create, "used")
    end

    test "a site admin has no Site filter, and another site's id in the address gives them their own",
         ctx do
      own = opened(ctx.site_conn, "used", "&site=" <> ctx.other.site.id)
      refute has_element?(own, "#tool-site")
      assert unmarked(tile(own, "used")) =~ ~r/Used by\s*1 workflow\b/
      refute render(own) =~ Routes.workflow_path(workflow_id(ctx.other))
      assert render(own) =~ Routes.workflow_path(workflow_id(ctx))
    end

    defp opened_at(conn, path) do
      {:ok, view, _html} = live(conn, path)
      settled(view)
    end

    defp sites_in(html, names), do: Enum.filter(names, &(html =~ &1))

    defp workflow_id(%{site: site, admin: admin}),
      do:
        MishkaAutomation.Workflow
        |> Ash.read!(actor: admin, tenant: site.id)
        |> hd()
        |> Map.fetch!(:id)
  end

  test "a master on All sites reads Calls today, Asked and Refused of every site", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])
    run!(ctx, workflow!(ctx, @create))
    other = automation_site(%{})
    run!(other, workflow!(other, @create))

    {:ok, view, _html} = live(log_in(build_conn_for_host(), master), Routes.tool_path(@create))
    render_async(view)

    assert unmarked(tile(view, "calls")) =~ ~r/Calls today\s*2\D/
    refute unmarked(tile(view, "calls")) =~ "pick a site"
    assert unmarked(tile(view, "refused")) =~ ~r/\d/
    assert bars(view) |> Enum.sum() == 2
  end

  test "a block rule added or lifted elsewhere reaches the open page without a reload", ctx do
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create))
    render_async(view)
    refute has_element?(view, "[data-testid=tool-blocked]")

    {:ok, rule} =
      Ash.create(
        MishkaAutomation.BlockRule,
        %{pattern: "automation_test:*:create", why: "Not here"},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    settled(view)
    assert has_element?(view, "[data-testid=tool-blocked]", "Blocked by a rule")

    :ok = Ash.destroy(rule, actor: ctx.admin, tenant: ctx.site.id)
    settled(view)
    refute has_element?(view, "[data-testid=tool-blocked]")
  end

  defp agent!(ctx, name),
    do:
      Ash.Seed.seed!(MishkaAutomation.HubClient, %{
        site_id: ctx.site.id,
        kind: :agent,
        name: name,
        group: "all",
        user_id: ctx.admin.id,
        sign_in: Ash.UUIDv7.generate(),
        ends_at: DateTime.add(DateTime.utc_now(), 30, :day)
      })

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
    fresh = "[data-testid=tool-call-line][data-fresh=true].mk-new"
    assert has_element?(view, fresh)

    # What was there when the page was opened is no new call.
    {:ok, again, _html} = live(ctx.site_conn, Routes.tool_path(@create, "calls"))
    render_async(again)
    assert [_one] = lines(again)
    refute has_element?(again, fresh)
  end

  test "a tool that may never be called counts each call refused", ctx do
    never!(ctx, @destroy)

    Ash.Seed.seed!(HubCall, %{
      site_id: ctx.site.id,
      group: "all",
      tool: @destroy,
      outcome: :refused
    })

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@destroy))
    render_async(view)
    assert tile(view, "calls") =~ "it may never be called"
    assert tile(view, "refused") =~ "1"

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@destroy, "calls"))
    render_async(view)
    assert has_element?(view, "[data-testid=tool-call-line]", "Refused")
    refute has_element?(view, "[data-testid=tool-call-line]", "Answered")
  end

  test "a call of a run a master started says a master, never nobody", ctx do
    {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :alone)
    workflow = workflow!(ctx, @create)
    master = create_user_with_permissions!(["*"], [])
    start_run!(%{workflow_id: workflow.id, input: %{}}, actor: master, tenant: ctx.site.id)
    drain()

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "calls"))
    render_async(view)
    assert has_element?(view, "[data-testid=tool-call-line]", "A master")
    refute has_element?(view, "[data-testid=tool-call-line]", "nobody")
    refute render(view) =~ to_string(master.email)
  end

  test "a call through the hub names who it acts as: the person, or the bot, never a made-up address",
       ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    bot = MishkaAutomation.make_bot!(%{name: "Desk bot", job: "Answers from the notes."}, opts)
    nameless = MishkaAutomation.make_bot!(%{name: "Old bot", job: "Answers too."}, opts)

    MishkaCmsCore.Accounts.User
    |> Ash.get!(nameless.account_id, authorize?: false)
    |> Ash.Seed.update!(%{name: nil})

    for user_id <- [ctx.admin.id, bot.account_id, nameless.account_id] do
      Ash.Seed.seed!(HubCall, %{
        site_id: ctx.site.id,
        group: "all",
        tool: @create,
        outcome: :ok,
        user_id: user_id
      })
    end

    master = create_admin("master-calls@example.com")
    :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)

    for conn <- [ctx.site_conn, log_in(build_conn_for_host(), master)] do
      {:ok, view, _html} = live(conn, Routes.tool_path(@create, "calls"))
      render_async(view)
      line = "[data-testid=tool-call-line]"
      assert has_element?(view, line, MishkaAutomation.People.display(ctx.admin))
      assert has_element?(view, line, "Desk bot")
      assert has_element?(view, line, "A bot")
      refute has_element?(view, line, "nobody")
      refute render(view) =~ "bots.invalid"
    end
  end

  test "a call of another day says its day, one of today only its time", ctx do
    {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :alone)
    workflow = workflow!(ctx, @create)
    run!(ctx, workflow)
    run!(ctx, workflow)
    then = DateTime.add(DateTime.utc_now(), -3, :day)

    MishkaAutomation.Repo.query!(
      """
      UPDATE mishka_automation_step_runs SET inserted_at = $1
      WHERE id = (SELECT id FROM mishka_automation_step_runs WHERE site_id = $2 AND tool = $3
                  ORDER BY inserted_at LIMIT 1)
      """,
      [then, Ecto.UUID.dump!(ctx.site.id), @create]
    )

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create, "calls"))
    render_async(view)

    assert [today, older] =
             view
             |> render()
             |> LazyHTML.from_fragment()
             |> LazyHTML.query("[data-testid=tool-call-at]")
             |> Enum.map(&String.trim(LazyHTML.text(&1)))

    assert {String.length(today), String.contains?(today, " ")} == {8, false}
    assert older == Localized.datetime(then, :MMMdHms)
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

  test "knowledge.search, which the Knowledge page links under its search field, is a read tool",
       ctx do
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path("knowledge.search"))

    assert has_element?(view, "h1", "Knowledge: search")
    assert has_element?(view, "[data-testid=tool-name]", "knowledge.search")
    assert has_element?(view, "[data-testid=tool-risk]", "Read")
    refute has_element?(view, "[data-testid=tool-state]", "Not installed")

    assert has_element?(
             view,
             "[data-testid=tool-facts]",
             "MishkaAutomation.Knowledge.Agent.read_hits"
           )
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

  test "Try it of a tool that reads opens the hub's Try it with the tool picked", ctx do
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@read))

    view |> element("[data-testid=tool-try]") |> render_click()
    assert_redirect(view, Routes.hub_path(try: @read))
  end

  test "Kept safe by the hub says what the hub holds for this tool, from the tool and the site's choice",
       ctx do
    {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :ask)
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create) <> "?tab=policy")

    assert has_element?(view, "[data-testid=tool-safe]", "Kept safe by the hub")

    assert has_element?(
             view,
             "[data-testid=tool-safe-read-only]",
             "A read-only key cannot call it"
           )

    assert has_element?(view, "[data-testid=tool-safe-ask]", "Ask first holds an agent")
    assert has_element?(view, "[data-testid=tool-safe-log]", "kept in the hub's call log")

    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@read) <> "?tab=policy")
    assert has_element?(view, "[data-testid=tool-safe-read-only]", "A read-only key may call it")
    refute has_element?(view, "[data-testid=tool-safe-ask]")
    safe = view |> element("[data-testid=tool-safe]") |> render() |> unmarked()
    assert safe =~ "The caller needs:"
    refute safe =~ "admin:dashboard"

    {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@read), :never)
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@read) <> "?tab=policy")
    assert has_element?(view, "[data-testid=tool-safe-read-only]", "No key may call it")

    {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@read), nil)
    {:ok, _set} = StandIns.set_tool(ctx.admin, ctx.site.id, Tools.of(@read), false)
    {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@read) <> "?tab=policy")
    assert has_element?(view, "[data-testid=tool-safe-read-only]", "No key may call it")
  end

  describe "Try it of a tool that changes things" do
    # The hub serves the tools of an extension the site has installed; a tool that names no
    # permission is for a person who holds the whole dashboard.
    setup %{site: site} do
      :ok = MishkaCmsCore.Install.Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
      boss = create_user_with_permissions!(["admin:dashboard:*"], site_id: site.id)
      %{boss_conn: log_in(build_conn_for_host(), boss)}
    end

    test "calls it through the hub's door as the person: alone runs, Ask first asks, a read-only key is refused",
         ctx do
      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :alone)
      {:ok, view, _html} = live(ctx.boss_conn, Routes.tool_path(@create))

      view |> element("[data-testid=tool-try]") |> render_click()
      assert has_element?(view, "#tool-try-window")

      try_it(view, %{name: "From Try it"}, "change")
      assert has_element?(view, "[data-testid=tool-try-result][data-tone=ok]")
      assert [%{tool: @create, outcome: :ok}] = hub_calls(ctx)

      {:ok, calls, _html} = live(ctx.boss_conn, Routes.tool_path(@create) <> "?tab=calls")
      render_async(calls)
      assert has_element?(calls, "[data-testid=tool-call-via]", words("through the MCP hub"))
      calls |> element("[data-testid=tool-call-line]") |> render_click()
      assert has_element?(calls, "[data-testid=tool-call]")
      refute has_element?(calls, "[data-testid=tool-call-run]")

      try_it(view, %{name: "Read only"}, "read_only")

      assert has_element?(
               view,
               "[data-testid=tool-try-result][data-tone=refused]",
               words("A read-only key cannot call a tool that changes things.")
             )

      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :ask)
      try_it(view, %{name: "Asked"}, "change")
      assert has_element?(view, "[data-testid=tool-try-result][data-tone=asked]")
      assert :asked in Enum.map(hub_calls(ctx), & &1.outcome)
    end

    test "a needed field left empty is refused under it, and nothing is called", ctx do
      {:ok, view, _html} = live(ctx.boss_conn, Routes.tool_path(@create))
      view |> element("[data-testid=tool-try]") |> render_click()
      assert has_element?(view, "#tool-try-args-form input[name='form[args][name]']")

      try_it(view, %{name: ""}, "change")

      assert render(view) =~ "name is required."
      refute has_element?(view, "[data-testid=tool-try-result]")
      assert hub_calls(ctx) == []
    end

    test "a refusal of the tool's own action stands under its field, and the person is brought to it",
         ctx do
      {:ok, view, _html} = live(ctx.boss_conn, Routes.tool_path("knowledge.save"))
      view |> element("[data-testid=tool-try]") |> render_click()

      for run <- ["call", "dry"] do
        try_it(view, %{title: "Only a title"}, "change", run)

        assert has_element?(
                 view,
                 "#tool-try-args-form [data-invalid] [name='form[args][text]']"
               )

        assert render(view) =~ "Write the text."
        refute has_element?(view, "[data-testid=tool-try-result]")
        assert hub_calls(ctx) == []

        assert [["focus_first", %{"to" => to}]] = after_submit(view, "tool-try-args-form-wrapper")
        assert to =~ "#tool-try-args-form-wrapper" and to =~ "[data-invalid]"
      end

      try_it(view, %{title: "A title", text: "Its text."}, "change", "dry")
      assert has_element?(view, "#tool-try-result[data-tone=dry]")
      assert [["focus", %{"to" => "#tool-try-result"}]] = after_submit(view, "tool-try")
    end

    test "Dry run checks it as the person and shows what it would set, and nothing is saved or logged",
         ctx do
      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :ask)
      {:ok, view, _html} = live(ctx.boss_conn, Routes.tool_path(@create))
      view |> element("[data-testid=tool-try]") |> render_click()
      assert has_element?(view, "[data-testid=tool-try-dry-run]")

      try_it(view, %{name: "Only a dry run"}, "change", "dry")

      assert has_element?(
               view,
               "[data-testid=tool-try-result][data-tone=dry]",
               words("Only a dry run")
             )

      try_it(view, %{name: "Read only"}, "read_only", "dry")

      assert has_element?(
               view,
               "[data-testid=tool-try-result][data-tone=refused]",
               words("A read-only key cannot call a tool that changes things.")
             )

      assert hub_calls(ctx) == []

      refute MishkaAutomation.Project
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)
             |> Enum.any?(&(&1.name == "Only a dry run"))

      assert Ash.read!(MishkaAutomation.Wait, tenant: ctx.site.id, authorize?: false) == []
    end

    test "a reader without the tool's permission is refused by the door", ctx do
      {:ok, view, _html} = live(ctx.site_conn, Routes.tool_path(@create))
      view |> element("[data-testid=tool-try]") |> render_click()
      try_it(view, %{name: "Nope"}, "change")

      assert has_element?(view, "[data-testid=tool-try-result][data-tone=refused]")
      assert Enum.all?(hub_calls(ctx), &(&1.outcome == :refused))
    end
  end

  defp try_it(view, args, key, run \\ "call") do
    view
    |> form("#tool-try-args-form", form: %{args: args, key: key})
    |> render_submit(%{form: %{run: run}})

    render(view)
  end

  defp hub_calls(ctx) do
    HubCall
    |> Ash.Query.filter(tool == ^@create)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp activity(site_id),
    do: MishkaCmsCore.Activity.Query.page(%{site_id: site_id, limit: 20, resource: @tool_lines})
end
