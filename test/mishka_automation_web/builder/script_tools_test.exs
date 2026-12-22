# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.ScriptToolsTest do
  @moduledoc """
  The Builder's Lua help and Test run (#94). Under a script step's code the help opens, lists what a
  script may call, narrows as you type and shows an entry's page; a group's Lua Done when shows
  the counts it reads. Test run runs the code as it is now on the sample input and shows the result,
  or the error in the rail, keeping the sample; a person without the script permission reads the
  help but the button is disabled with the reason, and a save of it is refused.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @tried [:mishka_cms, :automation_script, :tried]

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("owner@example.com")
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{admin: admin, project: project}
  end

  defp workflow(%{site: site, admin: admin, project: project}, code) do
    draft = %{
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{
          "key" => "main",
          "name" => "Main",
          "x" => 40,
          "y" => 40,
          "mode" => "together",
          "rules" => %{"join" => "script", "join_options" => %{"expression" => "ok > 0"}}
        }
      ],
      "steps" => [
        %{
          "id" => "lua",
          "group" => "main",
          "type" => "script.lua",
          "name" => "Lua",
          "settings" => %{"code" => code, "time_limit_ms" => 200}
        }
      ],
      "metadata" => %{"placed" => true}
    }

    create_workflow!(%{name: "Lua", project_id: project.id, draft: draft},
      actor: admin,
      tenant: site.id
    )
  end

  defp person(%{site: site, admin: admin, project: project}, permissions) do
    user =
      create_admin("p#{System.unique_integer([:positive])}@example.com", site.id, permissions)

    MishkaAutomation.add_member!(
      %{project_id: project.id, user_id: user.id, role: :editor},
      actor: admin,
      tenant: site.id
    )

    user
  end

  defp open_help(view, id) do
    view |> element("##{id}-open") |> render_click()
    view
  end

  defp entries(view),
    do:
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=script-help-entry]")
      |> LazyHTML.attribute("data-entry")

  defp completions(view, scope) do
    [json] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#{scope} [phx-hook=PbCodeEditor][data-language=lua]")
      |> LazyHTML.attribute("data-completions")

    json |> Jason.decode!() |> Enum.map(& &1["label"])
  end

  defp test_run(view, input) do
    view
    |> form("#script-try-lua-form-0-form", %{"form" => %{"input" => input}})
    |> render_submit()

    render(view)
  end

  describe "a person who writes Lua" do
    setup ctx do
      user =
        person(ctx, ["admin:dashboard:automation:workflow", "admin:dashboard:automation:script"])

      %{user: user, conn: log_in(build_conn_for_host(), user)}
    end

    test "the help lists what a script may call, narrows as you type and shows a page", ctx do
      workflow = workflow(ctx, "return 1")
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "lua"))

      refute has_element?(view, "[data-testid=script-help-entry]")

      listed = view |> open_help("script-help-lua") |> entries()
      assert "action:automation.runs.list" in listed
      assert "function:log" in listed

      view
      |> element("#script-help-lua-search-form")
      |> render_change(%{"form" => %{"query" => "workflows"}})

      assert entries(view) == ["action:automation.workflows.list"]

      view |> element("[data-entry='action:automation.workflows.list']") |> render_click()
      assert has_element?(view, "[data-testid=script-help-doc]", "automation.workflows.list")

      view |> element("#script-help-lua-back") |> render_click()
      assert entries(view) == ["action:automation.workflows.list"]

      view |> element("#script-help-lua-search-form") |> render_submit()
      assert entries(view) == listed
    end

    test "a group's Lua Done when shows the counts it reads", ctx do
      workflow = workflow(ctx, "return 1")
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, group: "main"))

      listed = view |> open_help("script-help-group-main") |> entries()
      assert listed == Enum.map(~w(total needed ok refused failed open), &("value:" <> &1))
    end

    test "the Lua code boxes offer what a script may call, and a Done when its counts", ctx do
      workflow = workflow(ctx, "return 1")
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "lua"))

      offered = completions(view, "#step-setup-lua-form")
      assert "input" in offered
      assert "log" in offered
      assert "automation.runs.list" in offered

      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, group: "main"))

      assert completions(view, "[data-testid=group-setup]") ==
               ~w(total needed ok refused failed open)
    end

    test "Test run says an empty table comes back as [], even from an empty map", ctx do
      workflow = workflow(ctx, "return input().input")
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "lua"))

      assert has_element?(view, "[data-testid=script-try-empty-table]", "empty table")

      test_run(view, ~s({"input": {}}))

      assert has_element?(view, "[data-testid=script-try-value]", "[]")
    end

    test "Test run shows what the code returns and logs, and keeps the sample", ctx do
      ref = watch_telemetry([@tried])
      workflow = workflow(ctx, ~s|log("hi")\nreturn { hello = input().input.name }|)
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "lua"))

      html = test_run(view, ~s({"input": {"name": "Ada"}}))

      assert has_element?(view, "[data-testid=script-try-result][data-outcome=ok]")
      assert has_element?(view, "[data-testid=script-try-value]", "Ada")
      assert has_element?(view, "[data-testid=script-try-log]", "hi")
      assert html =~ "Nothing the script wrote was kept"
      assert has_element?(view, "#script-try-lua-form-1-form textarea", "Ada")

      workflow_id = workflow.id
      assert_received {@tried, ^ref, _m, %{workflow_id: ^workflow_id, outcome: :ok}}
    end

    test "Test run hides a secret the code returned or logged", ctx do
      code = ~s|log("token=t0k")\nreturn { api_key = "sk-tried", tokens_in = 12 }|
      workflow = workflow(ctx, code)
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "lua"))
      test_run(view, "{}")

      result = view |> element("[data-testid=script-try-result]") |> render()
      refute result =~ "sk-tried"
      refute result =~ "t0k"
      assert result =~ "12"
      assert result =~ "[hidden]"
    end

    test "Test run shows a compile error and a script past its time in the rail", ctx do
      workflow = workflow(ctx, "return (1 +")
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "lua"))

      test_run(view, "{}")

      assert has_element?(view, "[data-testid=script-try-result][data-outcome=failed]")
      assert has_element?(view, "[data-testid=script-try-error]", "does not compile")

      workflow = workflow(ctx, "while true do end")
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "lua"))

      test_run(view, "{}")

      assert has_element?(view, "[data-testid=script-try-error]", "200 ms")
    end

    test "a Test run of another site's workflow is refused", ctx do
      other = automation_site(%{})
      theirs = create_workflow!([project_id: other.project.id, name: "Theirs"], opts(other))

      assert {:error, error} =
               MishkaAutomation.Builder.ScriptTry
               |> Ash.Changeset.for_create(
                 :try,
                 %{input: %{}, workflow_id: theirs.id, code: "return 1"},
                 actor: ctx.user
               )
               |> Ash.create()

      assert Exception.message(error) =~ "This workflow is not one you may try"
    end
  end

  describe "a person without the script permission" do
    setup ctx do
      user = person(ctx, ["admin:dashboard:automation:workflow"])
      %{user: user, conn: log_in(build_conn_for_host(), user)}
    end

    test "reads the help; Test run is disabled with why, and a save of it is refused", ctx do
      ref = watch_telemetry([@tried])
      workflow = workflow(ctx, "return 1")
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "lua"))

      assert "function:input" in (view |> open_help("script-help-lua") |> entries())

      assert has_element?(view, "#script-try-lua-form-0-form button[type=submit][disabled]")
      assert has_element?(view, "[data-testid=script-try-refused]", "script permission")

      test_run(view, "{}")
      refute has_element?(view, "[data-testid=script-try-result]")
      refute_received {@tried, ^ref, _m, _meta}

      assert {:error, error} =
               MishkaAutomation.Builder.ScriptTry
               |> Ash.Changeset.for_create(
                 :try,
                 %{input: %{}, workflow_id: workflow.id, step_id: "lua", code: "return 1"},
                 actor: ctx.user
               )
               |> Ash.create()

      assert Exception.message(error) =~ "A Test run needs the script permission"
      assert_received {@tried, ^ref, _m, %{outcome: :refused}}
    end
  end
end
