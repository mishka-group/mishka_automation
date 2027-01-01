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

  import MishkaAutomation.Test.EditorSession
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomationWeb.Builder.{Library, StepRail}
  alias MishkaAutomationWeb.Design.Icons
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => []
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("automation@example.com")
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      create_workflow!(%{name: "Walk", project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{workflow: workflow, admin: admin}
  end

  defp step_line(view, id) do
    view
    |> element("#pb-graph-node-#{id} [data-testid=automation-step][data-step='#{id}']")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
  end

  # A step of `type` dropped from the library and opened, on its Setup as it is not set up yet.
  defp added(conn, workflow, type) do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    view
    |> element("#pb-graph")
    |> render_hook("graph_drop", %{"entry" => "steps:" <> type, "container" => "main"})

    id = type |> String.split(".") |> List.last()
    view |> element("#pb-graph-node-#{id}") |> render_click()
    view
  end

  defp said(view, at), do: view |> element(at) |> render() |> unmarked()

  # The builder again at once, with no wait for the save: it opens on the change that is being saved.
  defp reopened(conn, workflow, step),
    do: live(conn, Routes.builder_path(workflow.id, step: step))

  defp saved_step(workflow, id) do
    :ok = written!(workflow)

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

      {:ok, view, _html} = reopened(conn, workflow, type)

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
      {:ok, module} = MishkaAutomation.Plugins.fetch(:step_types, type)
      assert line =~ module.info().summary
    end
  end

  test "a key typed into a web call's headers is said under them and never saved; the rest is", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    view
    |> element("#pb-graph")
    |> render_hook("graph_drop", %{"entry" => "steps:http", "container" => "main"})

    view |> element("#pb-graph-node-http") |> render_click()

    type = fn settings ->
      view
      |> form("#step-setup-http-form", %{"form" => %{"settings" => settings}})
      |> render_change()

      saved = MishkaAutomationWeb.Builder.Document.to_draft(session(workflow).document)

      {view |> element("#step-setup-http-form") |> render() |> unmarked(),
       Enum.find(saved["steps"], &(&1["id"] == "http"))["settings"]}
    end

    refused = ~s(carries a secret. Save it as a connection in Settings)
    url = "https://example.com/orders"

    # As it is typed letter by letter: the value may come before the name is whole.
    for headers <- [
          ~s({"accept": "text/plain", "Authorization": "made-up-wor),
          ~s({"accept": "text/plain", "Authorization": "made-up-word"}),
          ~s({"accept": "text/plain", "x-note": "Bearer made-up-word"})
        ] do
      {html, settings} = type.(%{"url" => url, "headers" => headers})
      assert html =~ refused
      assert html =~ "made-up-wor", "what was typed is still in its field"
      assert settings["url"] == url
      refute inspect(settings) =~ "made-up-wor"
    end

    refute inspect(session(workflow)) =~ "made-up-wor", "nor the undo list, nor another page"

    {html, settings} = type.(%{"url" => url, "headers" => ~s({"accept": "text/plain"})})
    refute html =~ refused
    assert settings["headers"] == %{"accept" => "text/plain"}
    assert saved_step(workflow, "http")["settings"]["headers"] == %{"accept" => "text/plain"}
  end

  test "a Use a CMS tool step says who sees what it hands the tool, and another step nothing", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    note = "they see what this step hands the tool."

    for {type, id, said?} <- [{"cms.tool_call", "tool_call", true}, {"delay", "delay", false}] do
      view
      |> element("#pb-graph")
      |> render_hook("graph_drop", %{"entry" => "steps:" <> type, "container" => "main"})

      view |> element("#pb-graph-node-#{id}") |> render_click()
      assert has_element?(view, "#step-setup-#{id}-form")
      assert has_element?(view, "#step-setup-#{id}-form", note) == said?
    end
  end

  for type <- ~w(github.pull_news github.pull_request github.new_issue) do
    test "a #{type} step says under its fields which connection the site has instead", ctx do
      type = unquote(type)
      "github." <> id = type

      MishkaAutomation.create_connection!(
        %{
          name: "GitHub bearer",
          kind: "bearer",
          secret: "a-plain-token-of-the-test",
          base_url: "https://api.github.com"
        },
        actor: ctx.admin,
        tenant: ctx.site.id
      )

      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(ctx.workflow.id))

      view
      |> element("#pb-graph")
      |> render_hook("graph_drop", %{"entry" => "steps:" <> type, "container" => "main"})

      view |> element("#pb-graph-node-#{id}") |> render_click()
      said = view |> element("#step-setup-#{id}-form") |> render() |> LazyHTML.from_fragment()
      said = said |> LazyHTML.text() |> unmarked()

      assert said =~ ~s|"GitHub bearer" is a connection of the kind "A bearer token".|
      assert said =~ ~s|This step takes only the kind "A GitHub token"|
    end
  end

  test "a tool's values that are no JSON are refused in words, with an example" do
    settings = %{"tool" => "automation:project:read", "args" => ~s({"title": )}
    step = %{"id" => "read", "group" => "main", "type" => "cms.tool_call", "name" => "Read"}
    draft = Map.put(@draft, "steps", [Map.put(step, "settings", settings)])

    assert {:error, errors} = MishkaAutomation.Workflow.Draft.definition(draft)

    said =
      errors
      |> MishkaAutomation.Resources.Changes.Draft.listed()
      |> Enum.map_join("\n", & &1["message"])

    assert unmarked(said) =~ ~s(Args must be a JSON object, such as {"title": "Hello"}.)
  end

  test "a Write to the log step offers its level, info first, and keeps the text typed",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    view
    |> element("#pb-graph")
    |> render_hook("graph_drop", %{"entry" => "steps:flow.log", "container" => "main"})

    assert step_line(view, "log") =~ "not set up yet"
    view |> element("#pb-graph-node-log") |> render_click()

    assert has_element?(
             view,
             "#step-setup-log-form select[name='form[settings][level]'] option[selected][value=info]"
           )

    view
    |> form("#step-setup-log-form", %{
      "form" => %{"settings" => %{"level" => "warn", "message" => "Order {{input.id}} waits"}}
    })
    |> render_change()

    refute step_line(view, "log") =~ "not set up yet"

    assert saved_step(workflow, "log")["settings"] == %{
             "level" => "warn",
             "message" => "Order {{input.id}} waits"
           }
  end

  test "a Lua script step's code and limits are kept as typed, under a code editor naming what it may call",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    view
    |> element("#pb-graph")
    |> render_hook("graph_drop", %{"entry" => "steps:script.lua", "container" => "main"})

    view |> element("#pb-graph-node-lua") |> render_click()
    assert has_element?(view, "#step-setup-lua-form textarea[name='form[code]']")
    assert has_element?(view, "#step-setup-lua-form", "automation.runs.list")

    code = "local data = input()\nreturn { n = 1 }"

    view
    |> form("#step-setup-lua-form", %{"form" => %{"code" => code, "time_limit_ms" => "300"}})
    |> render_change()

    {:ok, view, _html} = reopened(conn, workflow, "lua")

    assert saved_step(workflow, "lua")["settings"] == %{"code" => code, "time_limit_ms" => 300}
    assert has_element?(view, "#step-setup-lua-form [name='form[time_limit_ms]'][value='300']")

    assert view |> element("#step-setup-lua-form textarea[name='form[code]']") |> render() =~
             "input()"
  end

  test "a trigger tile is pressed, never dragged, and says so when carried a little",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    assert has_element?(
             view,
             "[data-graph-entry$='trigger.schedule'][draggable=false][data-drag-tip*='chosen start']"
           )

    assert has_element?(view, "[data-graph-entry$='steps:delay'][draggable=true]")
    refute has_element?(view, "[data-graph-entry$='steps:delay'][data-drag-tip]")
  end

  test "Expected status codes keeps a list, whether one code or several are typed",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    view
    |> element("#pb-graph")
    |> render_hook("graph_drop", %{"entry" => "steps:health_check", "container" => "main"})

    for {typed, kept} <- [{"200", [200]}, {"200, 201", [200, 201]}, {"[204]", [204]}] do
      {:ok, view, _html} = reopened(conn, workflow, "health_check")

      view
      |> form("#step-setup-health_check-form", %{
        "form" => %{"settings" => %{"url" => "https://example.com", "expect_status" => typed}}
      })
      |> render_change()

      {:ok, _view, _html} = reopened(conn, workflow, "health_check")
      settings = saved_step(workflow, "health_check")["settings"]
      assert settings["expect_status"] == kept

      assert {:ok, _settings} =
               MishkaAutomation.StepType.HealthCheck.Settings.builder(settings)
    end
  end

  for type <- ~w(approval question) do
    test "a #{type} step's Who answers searches the site's people by email and keeps the picked",
         %{conn: conn, workflow: workflow, site: site} do
      type = unquote(type)
      opens = ["admin:dashboard:automation:decision"]
      mate = create_user_with_permissions!(opens, site_id: site.id, email: "mate.one@site.test")
      create_user!(site_id: site.id, email: "mate.buyer@site.test")

      stranger =
        create_user_with_permissions!(opens,
          site_id: create_site!().id,
          email: "mate.two@elsewhere.test"
        )

      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

      view
      |> element("#pb-graph")
      |> render_hook("graph_drop", %{"entry" => "steps:" <> type, "container" => "main"})

      view |> element("#pb-graph-node-#{type}") |> render_click()
      picker = "[id^=multi-select-step-setup-#{type}][id$=-answered_by]"

      view
      |> element(picker)
      |> render_hook("relation_search", %{"filter" => "answered_by", "value" => "mate"})

      assert render(view) =~ "Mate One"
      refute render(view) =~ "Mate Two"
      refute render(view) =~ "Mate Buyer"

      view
      |> element(picker)
      |> render_hook("relation_toggle", %{
        "filter" => "answered_by",
        "id" => mate.id,
        "label" => "Mate One"
      })

      {:ok, view, _html} = reopened(conn, workflow, type)
      assert saved_step(workflow, type)["settings"]["answered_by"] == ["user:" <> mate.id]
      refute ("user:" <> stranger.id) in saved_step(workflow, type)["settings"]["answered_by"]
      assert has_element?(view, "#step-setup-#{type}-form", "Mate One")
      refute has_element?(view, "#step-setup-#{type}-form", "mate.one@site.test")
      refute said(view, "#step-setup-#{type}-form") =~ "cannot open Decisions now"

      mate
      |> Ash.Changeset.for_update(:assign_permissions, %{permission_ids: []},
        authorize?: false,
        tenant: site.id
      )
      |> Ash.update!()

      {:ok, view, _html} = reopened(conn, workflow, type)
      assert said(view, "#step-setup-#{type}-form") =~ "1 of them cannot open Decisions now"
    end
  end

  describe "a step of a workflow that names who answers its cards" do
    setup %{workflow: workflow, site: site, admin: admin} do
      ann = create_user!(site_id: site.id, email: "ann.one@site.test")
      cards = %{"cards" => %{"answered_by" => [ann.id]}}
      draft = Map.put(@draft, "metadata", cards)
      opts = [actor: admin, tenant: site.id]
      %{workflow: MishkaAutomation.save_draft!(workflow, draft, opts), ann: ann}
    end

    test "asks them while its own Who answers is empty, and says so by name", ctx do
      %{conn: conn, workflow: workflow} = ctx
      view = added(conn, workflow, "approval")
      setup = "#step-setup-approval-form"

      view
      |> form(setup, %{"form" => %{"settings" => %{"prompt" => "Go?"}}})
      |> render_change()

      assert step_line(view, "approval") =~ "Ask for approval"
      refute step_line(view, "approval") =~ "not set up yet"
      assert said(view, setup) =~ "Left empty, the people of the workflow answer: Ann One."
      assert saved_step(workflow, "approval")["settings"]["answered_by"] in [nil, []]

      {:ok, view, _html} = reopened(conn, workflow, "approval")
      refute step_line(view, "approval") =~ "not set up yet"
      assert said(view, setup) =~ "Left empty, the people of the workflow answer: Ann One."
    end

    test "says it of a tool that may ask first too", %{conn: conn, workflow: workflow} do
      view = added(conn, workflow, "cms.tool_call")

      assert said(view, "[data-testid=step-setup]") =~
               "Left empty, the people of the workflow answer: Ann One."
    end

    test "says nothing of them on a step that asks nobody", %{conn: conn, workflow: workflow} do
      refute conn |> added(workflow, "delay") |> render() |> unmarked() =~ "Left empty"
    end
  end

  test "a step of a workflow that names nobody promises no one, and stays to be set up",
       %{conn: conn, workflow: workflow} do
    view = added(conn, workflow, "approval")
    setup = "#step-setup-approval-form"

    view
    |> form(setup, %{"form" => %{"settings" => %{"prompt" => "Go?"}}})
    |> render_change()

    assert step_line(view, "approval") =~ "not set up yet"
    assert said(view, setup) =~ "Any one of them can answer."
    refute said(view, setup) =~ "Left empty"
  end

  test "a Wait step waits for a while by default, and keeps a clock time when set to wait until",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    view
    |> element("#pb-graph")
    |> render_hook("graph_drop", %{"entry" => "steps:delay", "container" => "main"})

    view |> element("#pb-graph-node-delay") |> render_click()
    mode = "#step-setup-delay-form select[name='form[settings][mode]']"
    assert has_element?(view, mode <> " option[selected][value=for]", "For a while")
    assert has_element?(view, mode <> " option[value=until]", "Until a time")

    view
    |> form("#step-setup-delay-form", %{
      "form" => %{"settings" => %{"mode" => "until", "until" => "09:30"}}
    })
    |> render_change()

    refute step_line(view, "delay") =~ "not set up yet"
    assert %{"mode" => "until", "until" => "09:30"} = saved_step(workflow, "delay")["settings"]
  end

  test "a Notify people step picks who is told from the site's people and keeps its title and text",
       %{conn: conn, workflow: workflow, site: site} do
    mate = create_user!(site_id: site.id, email: "mate.one@site.test")
    stranger = create_user!(site_id: create_site!().id, email: "mate.two@elsewhere.test")
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    view
    |> element("#pb-graph")
    |> render_hook("graph_drop", %{"entry" => "steps:cms.notify", "container" => "main"})

    assert step_line(view, "notify") =~ "not set up yet"
    view |> element("#pb-graph-node-notify") |> render_click()
    assert has_element?(view, "#step-setup-notify-form", "Who is told")
    picker = "[id^=multi-select-step-setup-notify][id$=-to]"

    view
    |> element(picker)
    |> render_hook("relation_search", %{"filter" => "to", "value" => "one mate"})

    assert render(view) =~ "Mate One"
    refute render(view) =~ "Mate Two"

    view
    |> element(picker)
    |> render_hook("relation_toggle", %{"filter" => "to", "id" => mate.id, "label" => "Mate One"})

    view
    |> form("#step-setup-notify-form", %{
      "form" => %{"settings" => %{"title" => "Order {{input.id}}", "text" => "It is in."}}
    })
    |> render_change()

    refute step_line(view, "notify") =~ "not set up yet"

    {:ok, view, _html} = reopened(conn, workflow, "notify")

    assert saved_step(workflow, "notify")["settings"] == %{
             "to" => ["user:" <> mate.id],
             "title" => "Order {{input.id}}",
             "text" => "It is in."
           }

    refute ("user:" <> stranger.id) in saved_step(workflow, "notify")["settings"]["to"]
    assert has_element?(view, "#step-setup-notify-form", "Mate One")
  end

  test "a Send an email step picks people, whoever starts the run and an address, all in one to",
       %{conn: conn, workflow: workflow, site: site} do
    mate = create_user!(site_id: site.id, email: "mate.one@site.test")
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    view
    |> element("#pb-graph")
    |> render_hook("graph_drop", %{"entry" => "steps:cms.send_email", "container" => "main"})

    assert step_line(view, "send_email") =~ "not set up yet"
    view |> element("#pb-graph-node-send_email") |> render_click()
    form = "#step-setup-send_email-form"
    picker = "[id^=multi-select-step-setup-send_email][id$=-people]"
    assert has_element?(view, form, "People who get it")

    view
    |> element(picker)
    |> render_hook("relation_search", %{"filter" => "people", "value" => "somebody@elsewhere"})

    assert has_element?(view, form, ~s(Anyone else goes under "Or an address" below.))

    view
    |> element(picker)
    |> render_hook("relation_toggle", %{
      "filter" => "people",
      "id" => mate.id,
      "label" => "Mate One"
    })

    written = %{"subject" => "Order {{input.id}}", "body" => "It is in."}

    for {field, value} <- Map.put(written, "starter", "true"),
        do: view |> form(form, %{"form" => %{field => value}}) |> render_change()

    refute step_line(view, "send_email") =~ "not set up yet"
    to = "starter, user:#{mate.id}"
    assert saved_step(workflow, "send_email")["settings"] == Map.put(written, "to", to)

    view |> form(form, %{"form" => %{"to" => "shop@example.org, role:editor"}}) |> render_change()
    {:ok, view, _html} = reopened(conn, workflow, "send_email")
    to = to <> ", shop@example.org, role:editor"
    assert saved_step(workflow, "send_email")["settings"] == Map.put(written, "to", to)
    assert has_element?(view, form, "Mate One")

    assert has_element?(
             view,
             form <> ~s( input[name="form[to]"][value="role:editor, shop@example.org"])
           )

    under = "#step-setup-send_email-field-to"
    red = under <> " [data-invalid]"
    refute has_element?(view, red)

    view |> form(form, %{"form" => %{"to" => "role:king"}}) |> render_change()
    assert view |> element(under) |> render() |> unmarked() =~ "is no role of a project"

    view |> form(form, %{"form" => %{"to" => "not an address"}}) |> render_change()
    assert view |> element(under) |> render() |> unmarked() =~ "This is no email address"
    assert has_element?(view, red)
    assert step_line(view, "send_email") =~ "not set up yet"
  end

  test "looking at an older version shows its step's fields, and leaving shows the draft's again",
       %{conn: conn, workflow: workflow, site: site, admin: admin} do
    opts = [actor: admin, tenant: site.id]
    step = %{"id" => "wait", "group" => "main", "type" => "delay", "name" => "Wait"}
    named = Map.put(@draft, "meta", %{"name" => "Walk"})
    first = Map.put(named, "steps", [Map.put(step, "settings", %{"seconds" => 1})])
    later = Map.put(named, "steps", [Map.put(step, "settings", %{"seconds" => 7})])

    workflow = MishkaAutomation.save_draft!(workflow, first, opts)
    start_run!(%{workflow_id: workflow.id, sandbox: true}, opts)

    {:ok, _} =
      MishkaAutomation.Builder.Publishing.publish(%{}, %{"note" => "First"}, %{
        id: workflow.id,
        actor: admin
      })

    MishkaAutomation.save_draft!(workflow, later, opts)
    [version] = MishkaAutomation.list_versions!(workflow.id, opts)

    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "wait"))
    seconds = "[data-testid=step-setup] [name='form[settings][seconds]']"
    assert has_element?(view, seconds <> "[value='7']")

    render_hook(view, "snapshot_look", %{"ref" => "version:" <> version.id})
    assert has_element?(view, seconds <> "[value='1']")

    render_hook(view, "snapshot_leave", %{})
    assert has_element?(view, seconds <> "[value='7']")
  end

  test "looking at an older version shows who answered then, offers no change, and leaving shows the draft's",
       %{conn: conn, workflow: workflow, site: site, admin: admin} do
    opts = [actor: admin, tenant: site.id]
    mate = create_user!(site_id: site.id, email: "mate.one@site.test")

    ask = fn answered_by ->
      %{
        "id" => "ask",
        "group" => "main",
        "type" => "approval",
        "name" => "Ask",
        "settings" => %{"prompt" => "Go?", "answered_by" => answered_by}
      }
    end

    named = Map.put(@draft, "meta", %{"name" => "Walk"})
    first = Map.put(named, "steps", [ask.(["role:publisher"])])
    later = Map.put(named, "steps", [ask.(["user:" <> mate.id])])

    workflow = MishkaAutomation.save_draft!(workflow, first, opts)
    start_run!(%{workflow_id: workflow.id, sandbox: true}, opts)

    {:ok, _} =
      MishkaAutomation.Builder.Publishing.publish(%{}, %{"note" => "First"}, %{
        id: workflow.id,
        actor: admin
      })

    MishkaAutomation.save_draft!(workflow, later, opts)
    [version] = MishkaAutomation.list_versions!(workflow.id, opts)

    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "ask"))
    setup = "[data-testid=step-setup]"
    picker = setup <> " [id^=multi-select-][id$=-answered_by]"
    assert has_element?(view, setup, "Mate One")

    other = create_user!(site_id: site.id, email: "other.one@site.test")

    view
    |> element(picker)
    |> render_hook("relation_toggle", %{
      "filter" => "answered_by",
      "id" => other.id,
      "label" => "Other One"
    })

    assert has_element?(view, setup, "Other One")

    render_hook(view, "snapshot_look", %{"ref" => "version:" <> version.id})
    refute has_element?(view, setup, "Mate One")
    refute has_element?(view, setup, "Other One")
    refute has_element?(view, picker <> " input:not([disabled])")

    render_hook(view, "snapshot_leave", %{})
    assert has_element?(view, setup, "Mate One")
    assert has_element?(view, setup, "Other One")
    assert has_element?(view, picker)
  end

  test "a step's Setup on a page that only watches changes neither draft",
       %{conn: conn, workflow: workflow, site: site, admin: admin} do
    step = %{"id" => "wait", "group" => "main", "type" => "delay", "name" => "Wait"}
    draft = Map.put(@draft, "steps", [Map.put(step, "settings", %{"seconds" => 1})])
    MishkaAutomation.save_draft!(workflow, draft, actor: admin, tenant: site.id)

    {:ok, first, _html} = live(conn, Routes.builder_path(workflow.id, step: "wait"))
    {:ok, second, _html} = live(conn, Routes.builder_path(workflow.id, step: "wait"))
    render(first)
    render(second)
    assert has_element?(first, "#pb-kind-watching")

    first
    |> form("#step-setup-wait-form", %{"form" => %{"settings" => %{"seconds" => "9"}}})
    |> render_change()

    seconds = "#step-setup-wait-form [name='form[settings][seconds]']"
    assert has_element?(second, seconds <> "[value='1']")
    render_async(second)
    assert saved_step(workflow, "wait")["settings"]["seconds"] == 1
    refute step_line(second, "wait") =~ "9"
  end

  test "the run log keeps the latest run when the kept copy and the panes come back on mount",
       %{conn: conn, workflow: workflow, site: site, admin: admin} do
    opts = [actor: admin, tenant: site.id]
    step = %{"id" => "wait", "group" => "main", "type" => "delay", "name" => "Wait"}
    named = Map.put(@draft, "meta", %{"name" => "Walk"})
    draft = Map.put(named, "steps", [Map.put(step, "settings", %{"seconds" => 1})])
    workflow = MishkaAutomation.save_draft!(workflow, draft, opts)
    run = start_run!(%{workflow_id: workflow.id, sandbox: true}, opts)
    number = MishkaAutomationWeb.Run.Words.number(run)

    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    assert has_element?(view, "[data-testid=run-log-line]", number)

    token =
      MishkaCmsBuilder.Graph.Clipboard.sign(
        MishkaAutomation.TestEndpoint,
        {"wait", %{containers: [], nodes: [], edges: []}},
        %{user_id: admin.id, kind: "automation.workflow"}
      )

    render_hook(view, "clip_restore", %{"token" => token})
    render_hook(view, "panes", %{"left_hidden" => true, "rail_width" => 300})

    assert has_element?(view, "[data-testid=run-log-line]", number)
  end

  test "a publish the builder refuses keeps the note typed in its window",
       %{conn: conn, workflow: workflow, site: site, admin: admin} do
    step = %{"id" => "wait", "group" => "main", "type" => "delay", "name" => "Wait"}

    draft =
      Map.merge(@draft, %{
        "meta" => %{"name" => "Walk"},
        "steps" => [Map.put(step, "settings", %{"seconds" => 1})]
      })

    MishkaAutomation.save_draft!(workflow, draft, actor: admin, tenant: site.id)
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    render_click(view, "stage_publish", %{})
    assert has_element?(view, "[data-testid=builder-publish-window]")

    # Never tried holds it, so its button waits; a press on Enter in the form is still refused with why.
    assert has_element?(view, "[data-testid=builder-window-save][disabled][title]")

    view
    |> form("[data-testid=builder-publish-window] form", %{"form" => %{"note" => "Adds the loop"}})
    |> render_submit()

    assert has_element?(view, "[data-testid=builder-publish-window]")
    assert has_element?(view, "[data-testid=builder-publish-window] textarea", "Adds the loop")

    assert view |> element("[data-testid=publish-refused][role=alert]") |> render() |> unmarked() =~
             "Not published yet. This comes first:"

    # The reason stands at the head of a window that scrolls, so each press puts it in view and in
    # focus: it is drawn anew under its own id, and focused as it is mounted.
    refused = fn ->
      [refused] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=publish-refused][tabindex='-1']")
        |> LazyHTML.attributes()

      Map.new(refused)
    end

    first = refused.()
    assert first["phx-mounted"] =~ "focus"

    view |> form("[data-testid=builder-publish-window] form") |> render_submit()

    assert refused.()["phx-mounted"] =~ "focus"
    assert refused.()["id"] != first["id"]

    view |> element("[data-testid=publish-wait-fix]") |> render_click()
    refute has_element?(view, "[data-testid=builder-publish-window]")
    assert has_element?(view, "[data-testid=builder-preview-window]")
  end

  test "a step added from the library is chosen and its Step tab opens", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "main"))
    assert has_element?(view, "[data-testid=group-rail]")

    view
    |> element("#pb-graph")
    |> render_hook("graph_drop", %{"entry" => "steps:delay", "container" => "main"})

    assert has_element?(view, "[data-testid=step-rail]")

    assert has_element?(
             view,
             ~s([data-testid=step-rail-type][href="/admin/dashboard/automation/library/steps/delay"]),
             "Wait"
           )

    assert has_element?(view, "#pb-graph-node-delay[class*=ring-2]")
  end

  test "the Inspector's head says what the chosen step is, in its type's icon and colours" do
    head = fn type ->
      group = %Graph.Container{id: "main", label: "Main"}
      step = %Graph.Node{id: "it", type: type, label: "Mine", container: "main", data: %{}}
      graph = %Graph{nodes: [step], containers: [group]}

      %{line: line} =
        head = StepRail.head(%{session: %{selection: {:node, "it"}, document: graph}})

      text = line |> rendered_to_string() |> LazyHTML.from_fragment() |> LazyHTML.text()
      {head, text |> unmarked() |> String.split() |> Enum.join(" ")}
    end

    {agent, said} = head.("ai.agent")
    assert said == ~s(AI agent · in group "Main")
    assert agent.svg == Icons.path(Library.icon("ai.agent"))
    assert {agent.tile, agent.ink} == Library.colours("ai")

    assert {_ask, ~s(AI step · in group "Main")} = head.("ai.generate")
    assert {_wait, ~s(Wait · in group "Main")} = head.("delay")
    assert StepRail.head(%{session: %{selection: nil}}) == nil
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

    assert view |> element("[data-testid=step-by-hand-note]") |> render() =~
             "for drawing the graph by hand"

    assert has_element?(
             view,
             "#{form} select[name='form[settings][join]'] option[value=approvals]"
           )

    assert has_element?(
             view,
             "#{form} select[name='form[settings][on_failure]'] option[value=continue]"
           )

    for map <- ~w(retry join_options failure_options lane),
        do: refute(has_element?(view, "#{form} [name='form[settings][#{map}]']"))

    view
    |> form(form, %{"form" => %{"settings" => %{"join" => "count", "count" => "2"}}})
    |> render_change()

    {:ok, _view, _html} = reopened(conn, workflow, "join")
    assert %{"join" => "count", "count" => 2} = saved_step(workflow, "join")["settings"]
  end

  test "a Choose a path step gets its rules row by row, and is set up once it has one",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    view
    |> element("#pb-graph")
    |> render_hook("graph_drop", %{"entry" => "steps:condition", "container" => "main"})

    view |> element("#pb-graph-node-condition") |> render_click()
    assert unmarked(step_line(view, "condition")) =~ "not set up yet"

    form = "#step-setup-condition-form"
    view |> element("#{form} [phx-click=add_nested][phx-value-field=rules]") |> render_click()

    assert has_element?(view, "#{form} select[name='form[rules][0][op]'] option[value=gte]")
    assert has_element?(view, "#{form} span", words("Rule 1"))
    refute unmarked(render(view)) =~ "Rules 1"

    view
    |> form(form, %{
      "form" => %{
        "match" => "any",
        "rules" => %{"0" => %{"path" => "input.count", "op" => "gte", "value" => "3"}}
      }
    })
    |> render_change()

    refute unmarked(step_line(view, "condition")) =~ "not set up yet"

    {:ok, view, _html} = reopened(conn, workflow, "condition")

    assert %{
             "match" => "any",
             "rules" => [%{"path" => "input.count", "op" => "gte", "value" => "3"}]
           } = saved_step(workflow, "condition")["settings"]

    assert has_element?(view, "#{form} [name='form[rules][0][path]'][value='input.count']")

    view
    |> element("#{form} [phx-click=remove_nested][phx-value-field=rules][phx-value-index='0']")
    |> render_click()

    {:ok, view, _html} = reopened(conn, workflow, "condition")
    assert saved_step(workflow, "condition")["settings"]["rules"] in [nil, []]
    assert unmarked(step_line(view, "condition")) =~ "not set up yet"
  end

  test "a Choose a path step's rules name every start trigger.start may hold",
       %{conn: conn, workflow: workflow, admin: admin} do
    draft = %{
      "triggers" => [
        %{"type" => "manual"},
        %{"type" => "webhook", "key" => "refund", "group" => "back"}
      ],
      "groups" => [%{"key" => "main", "name" => "Main"}, %{"key" => "back", "name" => "Refunds"}],
      "steps" => [
        %{"id" => "choose", "group" => "main", "type" => "condition", "name" => "Choose"},
        %{"id" => "wait", "group" => "back", "type" => "delay", "name" => "Wait"}
      ]
    }

    {:ok, _saved} =
      MishkaAutomation.save_draft(workflow, draft, actor: admin, tenant: workflow.site_id)

    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "choose"))

    words =
      view
      |> element("#step-setup-choose-form")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()

    assert unmarked(words) =~ "trigger.start is the start a run began at"
    assert unmarked(words) =~ "trigger for Main" and unmarked(words) =~ "refund for Refunds"
  end

  test "a rule row whose operator takes no value draws no Compared with, and one that does draws it",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    view
    |> element("#pb-graph")
    |> render_hook("graph_drop", %{"entry" => "steps:condition", "container" => "main"})

    view |> element("#pb-graph-node-condition") |> render_click()
    form = "#step-setup-condition-form"
    view |> element("#{form} [phx-click=add_nested][phx-value-field=rules]") |> render_click()
    view |> element("#{form} [phx-click=add_nested][phx-value-field=rules]") |> render_click()

    rows = fn first, second ->
      view
      |> form(form, %{
        "form" => %{
          "rules" => %{
            "0" => %{"path" => "input.title", "op" => first},
            "1" => %{"path" => "input.count", "op" => second, "value" => "3"}
          }
        }
      })
      |> render_change()
    end

    rows.("empty", "gte")
    refute has_element?(view, "#{form} [name='form[rules][0][value]']")
    assert has_element?(view, "#{form} [name='form[rules][1][value]']")

    rows.("eq", "not_empty")
    assert has_element?(view, "#{form} [name='form[rules][0][value]']")
    refute has_element?(view, "#{form} [name='form[rules][1][value]']")
  end

  test "an address that names a group opens the Group tab on a fresh load", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "main"))

    assert has_element?(view, "[data-testid=group-rail]")
    refute has_element?(view, "[data-testid=step-rail-empty]")
  end

  test "a project's viewer is refused the editor, in words", %{site: site, workflow: workflow} do
    reader =
      create_admin(
        "reader@example.com",
        site.id,
        ~w(admin:dashboard:automation:workflow admin:dashboard:automation:project)
      )

    MishkaAutomation.add_member!(
      %{project_id: workflow.project_id, user_id: reader.id, role: :viewer},
      authorize?: false,
      tenant: site.id
    )

    conn = log_in(build_conn_for_host("localhost"), reader)

    assert {:error, {:redirect, %{to: to, flash: %{"error" => said}}}} =
             live(conn, Routes.builder_path(workflow.id))

    assert said =~ "not change it"
    assert to == Routes.workflow_path(workflow.id)
  end

  describe "a group inside a group" do
    setup %{site: site, workflow: workflow} do
      draft = %{
        "triggers" => [%{"type" => "manual"}],
        "groups" => [
          %{"key" => "main", "name" => "Main"},
          %{"key" => "each", "name" => "Each"},
          %{"key" => "after", "name" => "After"}
        ],
        "steps" => [],
        "pipes" => [%{"from" => "main", "to" => "after"}]
      }

      {:ok, workflow} =
        MishkaAutomation.save_draft(workflow, draft, authorize?: false, tenant: site.id)

      %{workflow: workflow}
    end

    defp inside(view, group, parent) do
      view
      |> form("#group-setup-#{group}-form", %{"form" => %{"parent" => parent}})
      |> render_change()
    end

    defp saved_group(workflow, key) do
      {:ok, saved} =
        Ash.get(MishkaAutomation.Workflow, workflow.id, action: :read_any, authorize?: false)

      Enum.find(saved.draft["groups"], &(&1["key"] == key))
    end

    test "the time limit is asked only of a group that runs at the same time or for each item",
         %{conn: conn, workflow: workflow} do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "each"))
      field = "#group-setup-each-form input[name='form[time_limit_seconds]']"
      refute has_element?(view, field)

      view
      |> form("#group-setup-each-form", %{"form" => %{"mode" => "together"}})
      |> render_change()

      assert has_element?(view, field)
    end

    test "If a step fails and Then name what the group takes while nothing is chosen, and keep it unset",
         %{conn: conn, workflow: workflow} do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "each"))
      failure = "#group-setup-each-form select[name='form[on_failure]']"
      then = "#group-setup-each-form select[name='form[retry_then]']"

      assert has_element?(
               view,
               failure <> " option[value='']",
               words("The workflow's default (Stop)")
             )

      assert has_element?(
               view,
               then <> " option[value='']",
               words("The workflow's default (Take the If-it-fails pipe)")
             )

      refute has_element?(view, failure <> " option", words("Select..."))
      refute has_element?(view, then <> " option", words("Select..."))

      view
      |> form("#group-setup-each-form", %{"form" => %{"mode" => "together"}})
      |> render_change()

      rules = live_group(workflow, "each")["rules"] || %{}
      refute Map.has_key?(rules, "on_failure")
      refute Map.has_key?(rules["retry"] || %{}, "then")
    end

    test "Level for this group offers the workflow's level and below, keeps a lower one and refuses a higher",
         %{conn: conn, workflow: workflow} do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "each"))
      select = "#group-setup-each-form select[name='form[level]']"

      assert has_element?(
               view,
               select <> " option",
               words("Same as the workflow (#{workflow.level})")
             )

      refute has_element?(view, select <> " option", words("Select..."))

      assert has_element?(view, select <> " option[value='1']")
      refute has_element?(view, select <> " option[value='#{workflow.level + 1}']")

      view |> form("#group-setup-each-form", %{"form" => %{"level" => "1"}}) |> render_change()
      assert %{"level" => 1} = live_group(workflow, "each")

      view |> form("#group-setup-each-form") |> render_change(%{"form" => %{"level" => "4"}})
      assert unmarked(render(view)) =~ "level is the workflow&#39;s (#{workflow.level}) or lower."
      assert %{"level" => 1} = live_group(workflow, "each")
    end

    for who <- [:site_admin, :master] do
      test "Budget for the group is kept in dollars, 0 is one, empty is none, less than a cent is refused: #{who}",
           %{conn: conn, workflow: workflow} do
        conn =
          case unquote(who) do
            :master ->
              log_in(build_conn_for_host(), create_user_with_permissions!(["admin:dashboard:*"]))

            :site_admin ->
              conn
          end

        {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "each"))
        field = "#group-setup-each-form input[name='form[budget]']"
        assert has_element?(view, field)
        assert unmarked(render(view)) =~ "Budget for the group"

        typed = fn amount ->
          view
          |> form("#group-setup-each-form", %{"form" => %{"budget" => amount}})
          |> render_change()

          live_group(workflow, "each")["budget"]
        end

        assert typed.("0.60") == 0.6
        assert typed.("0") == 0
        assert typed.("12") == 12.0

        assert typed.("0.001") == 12.0
        assert unmarked(render(view)) =~ "The budget for a group is 0, or from 0.01"
        assert typed.("-1") == 12.0
        assert typed.("") == nil

        typed.("0.60")
        {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "each"))
        assert has_element?(view, field <> "[value='0.6']")
      end
    end

    test "a for-each group asks How many times next to its list, and a count is kept as times",
         %{conn: conn, workflow: workflow} do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "each"))
      times = "#group-setup-each-form input[name='form[times]']"
      refute has_element?(view, times)

      view
      |> form("#group-setup-each-form", %{"form" => %{"mode" => "for_each"}})
      |> render_change()

      assert has_element?(view, times)
      assert render(view) =~ "How many times"

      view
      |> form("#group-setup-each-form", %{"form" => %{"mode" => "for_each", "times" => "4"}})
      |> render_change()

      assert %{"mode" => "for_each", "rules" => %{"times" => 4} = rules} =
               live_group(workflow, "each")

      refute Map.get(rules, "items")
    end

    defp live_group(workflow, id) do
      id_of = workflow.id

      {:ok, %{document: document}} =
        EditorSessionState.tokens()
        |> Enum.map(&DocumentSession.fetch/1)
        |> Enum.find(&match?({:ok, %{resource_id: ^id_of}}, &1))

      MishkaCmsBuilder.Graph.get(document, id).data
    end

    test "Done when says what done means, and switching back to in order drops the together rules",
         %{conn: conn, workflow: workflow} do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "each"))

      view
      |> form("#group-setup-each-form", %{"form" => %{"mode" => "together"}})
      |> render_change()

      assert render(view) =~ "When the group counts as done"

      view
      |> form("#group-setup-each-form", %{
        "form" => %{
          "mode" => "together",
          "join" => "count",
          "max_parallel" => "60",
          "time_limit_seconds" => "30"
        }
      })
      |> render_change()

      count = "#group-setup-each-form input[name='form[count]']"
      assert has_element?(view, count)

      view
      |> form("#group-setup-each-form", %{"form" => %{"count" => "1"}})
      |> render_change()

      assert %{"join" => "count", "count" => 1, "max_parallel" => 60} =
               live_group(workflow, "each")["rules"]

      view
      |> form("#group-setup-each-form", %{"form" => %{"mode" => "in_order"}})
      |> render_change()

      group = live_group(workflow, "each")
      rules = group["rules"] || %{}
      assert group["mode"] == "in_order"

      for key <- ~w(join count max_parallel time_limit_seconds),
          do: refute(Map.has_key?(rules, key))

      for key <- ~w(join count max_parallel time_limit_seconds),
          do: refute(has_element?(view, "#group-setup-each-form [name='form[#{key}]']"))
    end

    test "is chosen on the Group tab, saved, and drawn inside its parent", %{
      conn: conn,
      workflow: workflow
    } do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "each"))

      assert has_element?(
               view,
               "#group-setup-each-form select[name='form[parent]'] option[value=main]"
             )

      refute has_element?(
               view,
               "#group-setup-each-form select[name='form[parent]'] option[value=each]"
             )

      inside(view, "each", "main")

      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "each"))
      assert unmarked(saved_group(workflow, "each")["parent"]) == "main"
      assert has_element?(view, "#pb-graph-container-each[data-parent=main]")

      assert [title] =
               attribute_words(view, "#pb-graph-container-each [data-testid=group-mode]", "title")

      assert String.ends_with?(title, "Runs as one step of Main.")

      inside(view, "each", "")
      {:ok, _view, _html} = live(conn, Routes.builder_path(workflow.id, group: "each"))
      refute saved_group(workflow, "each")["parent"]
    end

    test "a group nested by a drag on the canvas shows its new parent on the open Group tab", %{
      conn: conn,
      workflow: workflow
    } do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "each"))

      refute has_element?(
               view,
               "#group-setup-each-form select[name='form[parent]'] option[selected][value=main]"
             )

      view
      |> element("#pb-graph")
      |> render_hook("graph_nest", %{"id" => "each", "container" => "main"})

      assert has_element?(view, "#pb-graph-container-each[data-parent=main]")

      assert has_element?(
               view,
               "#group-setup-each-form select[name='form[parent]'] option[selected][value=main]"
             )
    end

    defp nested!(workflow, site, steps) do
      draft = %{
        "triggers" => [%{"type" => "manual"}],
        "groups" => [
          %{"key" => "main", "name" => "Main"},
          %{"key" => "outer", "name" => "Outer"},
          %{"key" => "each", "name" => "Each", "parent" => "outer"}
        ],
        "steps" => steps,
        "pipes" => []
      }

      {:ok, workflow} =
        MishkaAutomation.save_draft(workflow, draft, authorize?: false, tenant: site.id)

      workflow
    end

    defp held_line(view) do
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=group-rail] > div:first-child > p")
      |> LazyHTML.text()
    end

    test "a group holding a group counts the steps inside it, and is not removed", %{
      conn: conn,
      workflow: workflow,
      site: site
    } do
      steps =
        for id <- ~w(one two),
            do: %{"id" => id, "type" => "delay", "name" => id, "group" => "each"}

      workflow = nested!(workflow, site, steps)
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "outer"))

      assert unmarked(held_line(view)) =~ "1 group · 2 steps"
      assert has_element?(view, "#group-remove[disabled][aria-describedby=group-remove-refused]")
      assert has_element?(view, "#group-remove-refused", words("Move its 2 steps"))
      refute has_element?(view, "#group-remove-confirm")
    end

    test "a group holding only an empty group is not removed, and says why", %{
      conn: conn,
      workflow: workflow,
      site: site
    } do
      workflow = nested!(workflow, site, [])
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "outer"))

      assert unmarked(held_line(view)) =~ "1 group · 0 steps"
      assert has_element?(view, "#group-remove[disabled]")
      assert has_element?(view, "#group-remove-refused", words("Take its inner group out"))
      refute has_element?(view, "#group-remove-confirm")

      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "each"))
      assert unmarked(held_line(view)) =~ "0 steps"
      refute unmarked(held_line(view)) =~ "group ·"
      refute has_element?(view, "#group-remove[disabled]")
      refute has_element?(view, "#group-remove-refused")

      view |> element("#group-remove") |> render_click()
      view |> element("#group-remove-confirm") |> render_click()

      refute has_element?(view, "#pb-graph-container-each")
    end

    test "a group with a pipe stays out, as the draft's nesting rule says", %{
      conn: conn,
      workflow: workflow
    } do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "after"))
      inside(view, "after", "main")

      {:ok, _view, _html} = live(conn, Routes.builder_path(workflow.id, group: "after"))
      refute saved_group(workflow, "after")["parent"]
    end
  end

  describe "a tool step's Setup" do
    test "picks its tool by name from the site's tools, and one that is gone stays named", ctx do
      draft = %{
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [
          %{
            "id" => "call",
            "group" => "main",
            "type" => "cms.tool_call",
            "name" => "Call",
            "settings" => %{"tool" => "gone:thing:do", "args" => %{}}
          }
        ]
      }

      opts = [actor: ctx.admin, tenant: ctx.workflow.site_id]
      workflow = MishkaAutomation.save_draft!(ctx.workflow, draft, opts)
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "call"))

      refute has_element?(view, "[name='form[settings][tool]'][type=text]")
      assert has_element?(view, "[name='form[settings][tool]'][value='gone:thing:do']")

      search = fn event, params ->
        view
        |> element("[id^=search-select-][id$='-settings.tool']")
        |> render_hook(event, Map.put(params, "filter", "settings.tool"))
      end

      search.("relation_focus", %{})
      search.("relation_search", %{"value" => "automation:project:create"})
      assert has_element?(view, "[role=option]", "automation:project:create")

      search.("relation_select", %{"id" => "automation:project:create"})
      [step] = MishkaAutomationWeb.Builder.Document.to_draft(session(workflow).document)["steps"]
      assert step["settings"]["tool"] == "automation:project:create"
    end
  end

  test "a schedule is asked in words and kept as its cron line, with its next starts", ctx do
    draft =
      Map.put(ctx.workflow.draft, "triggers", [
        %{
          "type" => "schedule",
          "settings" => %{"cron" => "0 9 * * *", "timezone" => "Asia/Dubai"}
        }
      ])

    {:ok, workflow} =
      MishkaAutomation.save_draft(ctx.workflow, draft,
        actor: ctx.admin,
        tenant: ctx.workflow.site_id
      )

    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "trigger"))
    form = "[data-testid=trigger-setup] form"

    pick = fn key, value ->
      view
      |> form(form, %{"form" => %{key => value}})
      |> render_change(%{"_target" => ["form", key]})
    end

    settings = fn ->
      [trigger] =
        MishkaAutomationWeb.Builder.Document.to_draft(session(workflow).document)["triggers"]

      trigger["settings"]
    end

    chosen = &"#{form} select[name='form[#{&1}]'] option[selected][value='#{&2}']"
    line = "#{form} input[name='form[cron]']"

    assert has_element?(view, chosen.("how_often", "day"))
    assert has_element?(view, "#{form} input[name='form[at]'][value='09:00']")
    assert has_element?(view, form, "Next starts")
    refute has_element?(view, line)

    # The day comes up with the week, picked, and what shows is what is kept.
    pick.("how_often", "week")
    assert has_element?(view, chosen.("weekday", "1"))
    assert %{"cron" => "0 9 * * 1", "timezone" => "Asia/Dubai"} = settings.()

    pick.("weekday", "0")
    assert settings.()["cron"] == "0 9 * * 0"

    pick.("how_often", "cron")
    assert has_element?(view, "#{line}[value='0 9 * * 0']")
    assert has_element?(view, form, "Five fields")

    pick.("cron", "*/30 8-17 * * 1-5")
    assert %{"cron" => "*/30 8-17 * * 1-5"} = kept = settings.()
    assert Map.keys(kept) -- ~w(cron timezone missed) == []

    pick.("how_often", "hour")
    assert settings.()["cron"] == "0 * * * *"
  end

  describe "a CMS event trigger's Setup" do
    @event_draft %{
      "triggers" => [
        %{"type" => "event", "settings" => %{"event" => "cms_core:media:after_create"}}
      ],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "wait",
          "group" => "main",
          "type" => "delay",
          "name" => "Wait",
          "settings" => %{"seconds" => 1}
        }
      ]
    }

    defp event_workflow(%{workflow: workflow, admin: admin}) do
      {:ok, workflow} =
        MishkaAutomation.save_draft(workflow, @event_draft,
          actor: admin,
          tenant: workflow.site_id
        )

      workflow
    end

    defp event_picker, do: "[data-testid=trigger-setup] [name='form[settings][event]']"

    defp kept_event(workflow) do
      [trigger] =
        MishkaAutomationWeb.Builder.Document.to_draft(session(workflow).document)["triggers"]

      trigger["settings"]["event"]
    end

    test "its event picker takes the rail's whole width, so an event reads on one line", ctx do
      workflow = event_workflow(ctx)
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "trigger"))

      assert has_element?(
               view,
               "[data-testid=trigger-setup] div.sm\\:col-span-2 > label[for$='_event']"
             )

      refute has_element?(
               view,
               "[data-testid=trigger-setup] div.sm\\:col-span-2 > label[for$='_only_when']"
             )
    end

    test "picks its event from the CMS events by search, never as free text", ctx do
      workflow = event_workflow(ctx)
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "trigger"))

      assert has_element?(
               view,
               "#{event_picker()}[type=hidden][value='cms_core:media:after_create']"
             )

      refute has_element?(view, "#{event_picker()}[type=text]")

      assert "Media: after create (one action) · cms_core:media:after_create" in attribute_words(
               view,
               "[data-testid=trigger-setup] input[role=combobox]",
               "value"
             )

      picker =
        "[data-testid=trigger-setup] [id='search-select-trigger-setup-event-settings.event']"

      view |> element(picker) |> render_hook("relation_focus", %{"filter" => "settings.event"})

      view
      |> element(picker)
      |> render_hook("relation_search", %{
        "filter" => "settings.event",
        "value" => "media:after_upd"
      })

      assert has_element?(
               view,
               "[data-testid=trigger-setup] [role=option]",
               words("Media: after update (one action)")
             )

      view
      |> element(picker)
      |> render_hook("relation_select", %{
        "filter" => "settings.event",
        "id" => "cms_core:media:after_update"
      })

      assert unmarked(kept_event(workflow)) == "cms_core:media:after_update"
    end

    test "a limit typed too low is said in words under its own field, and goes with a right one",
         ctx do
      workflow = event_workflow(ctx)
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "trigger"))

      type = fn most ->
        view
        |> form("[data-testid=trigger-setup] form", %{
          "form" => %{"settings" => %{"gather" => "true", "gather_most" => most}}
        })
        |> render_change()

        view |> element("[data-testid=trigger-setup]") |> render() |> unmarked()
      end

      assert type.("1") =~ "At most this many in one run must be from 2 to 10,000"
      refute render(view) =~ "The minimum number"
      refute type.("50") =~ "must be from 2 to 10,000"

      [trigger] =
        MishkaAutomationWeb.Builder.Document.to_draft(session(workflow).document)["triggers"]

      assert trigger["settings"]["gather_most"] == 50

      assert {:error, [error]} =
               MishkaAutomation.Workflow.Trigger.build(%{
                 type: "event",
                 settings: %{"event" => "cms_core:media:any_create", "gather_most" => 1}
               })

      assert unmarked(error.message) == "At most this many in one run must be from 2 to 10,000."
    end

    test "says under the event the fields it hands the run, as the Triggers tab does", ctx do
      workflow = event_workflow(ctx)
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "trigger"))

      note = "[data-testid=trigger-setup] [data-role=automation-info]"
      assert has_element?(view, note, "This event hands the run")
      assert view |> element(note) |> render() =~ "name"

      picker =
        "[data-testid=trigger-setup] [id='search-select-trigger-setup-event-settings.event']"

      view
      |> element(picker)
      |> render_hook("relation_select", %{
        "filter" => "settings.event",
        "id" => "cms_core:media:any_create"
      })

      assert kept_event(workflow) == "cms_core:media:any_create"
      assert has_element?(view, note, "This event hands the run")
    end

    test "an event no extension offers any more stays chosen under its key", ctx do
      gone =
        put_in(
          @event_draft,
          ["triggers", Access.at(0), "settings", "event"],
          "shop:order:after_paid"
        )

      {:ok, workflow} =
        MishkaAutomation.save_draft(ctx.workflow, gone,
          actor: ctx.admin,
          tenant: ctx.workflow.site_id
        )

      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "trigger"))

      assert has_element?(view, "#{event_picker()}[value='shop:order:after_paid']")

      assert has_element?(
               view,
               "[data-testid=trigger-setup] input[role=combobox][value='shop:order:after_paid']"
             )
    end
  end
end
