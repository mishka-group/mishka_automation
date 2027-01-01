# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.RunPanelTest do
  @moduledoc """
  The run log line opens into the run panel (its steps, the chosen step's settings, input, output
  and log), and the Level chip's drawer shows and lowers the level, on the builder page.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.EditorSession, only: [session: 1]
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Workflow.RaiseBack
  alias MishkaAutomationWeb.Builder.Code
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "meta" => %{"name" => "Weekly digest"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "fetch",
        "group" => "main",
        "type" => "http",
        "name" => "Fetch",
        "settings" => %{"method" => "POST", "url" => "https://example.com"}
      },
      %{
        "id" => "ask",
        "group" => "main",
        "type" => "approval",
        "name" => "Ask",
        "settings" => %{"prompt" => "Send it?", "answered_by" => ["role:publisher"]}
      }
    ]
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("automation@example.com")
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Ops"}, opts)

    workflow =
      %{name: "Weekly digest", project_id: project.id, draft: @draft}
      |> create_workflow!(opts)
      |> MishkaAutomation.publish_workflow!(opts)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{workflow: workflow, admin: admin, opts: opts}
  end

  defp sandbox_run!(%{workflow: workflow, opts: opts}) do
    run = start_run!(%{workflow_id: workflow.id, sandbox: true}, opts)
    drain()
    run
  end

  defp open_panel(view) do
    view |> element("[data-testid=run-log-expand]") |> render_click()
    render_async(view)
    view
  end

  defp step(view, id, rest),
    do: has_element?(view, "[data-testid=run-panel-step][data-step=#{id}]#{rest}")

  describe "the run panel" do
    test "before any run there is only the sandbox line", %{conn: conn, workflow: workflow} do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

      assert has_element?(view, "[data-testid=run-log-try]")
      refute has_element?(view, "[data-testid=run-log-expand]")
      refute has_element?(view, "[data-testid=run-panel]")
    end

    test "the line's dot has the colour of how the run ended", ctx do
      run = sandbox_run!(ctx)

      for {changes, dot} <- [
            {%{state: :succeeded}, "done"},
            {%{state: :failed}, "failed"},
            {%{state: :succeeded, warned: true}, "waiting"},
            {%{state: :cancelled}, "not_reached"},
            {%{state: :running}, "running"}
          ] do
        run
        |> Ash.reload!(ctx.opts)
        |> Ash.Seed.update!(Map.merge(%{warned: false}, changes))

        {:ok, view, _html} = live(ctx.conn, Routes.builder_path(ctx.workflow.id))
        assert has_element?(view, "[data-testid=run-log-dot][data-state=#{dot}]"), dot
      end

      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(ctx.workflow.id))
      refute has_element?(view, "[data-testid=run-log-dot][class*=success]")
    end

    test "opens closed, opens with the run's facts and steps, and closes again", ctx do
      sandbox_run!(ctx)
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(ctx.workflow.id))

      assert has_element?(view, "[data-testid=run-log-expand]")
      refute has_element?(view, "[data-testid=run-panel]")

      open_panel(view)

      assert has_element?(view, "[data-testid=run-panel-name]", words("Sandbox run #"))
      assert has_element?(view, "[data-testid=run-panel-state][data-state=succeeded]")
      assert has_element?(view, "[data-testid=run-panel-version]", words("pinned to v1"))
      assert has_element?(view, "[data-testid=run-panel-by]", words("started by"))
      assert has_element?(view, "[data-testid=run-panel-open]", words("Open the run"))
      assert has_element?(view, "[data-testid=run-panel-group][data-group=main]", words("Main"))
      assert step(view, "fetch", "[data-state=done]")
      assert step(view, "ask", "[data-state=done]")
      assert has_element?(view, "[data-testid=run-panel-held]", words("written down, not done"))
      assert has_element?(view, "[data-testid=run-panel-held]", words("answered by the sandbox"))

      view |> element("#automation-run-panel-drawer-close") |> render_click()
      refute has_element?(view, "[data-testid=run-panel]")
      assert has_element?(view, "[data-testid=run-log-expand]")
    end

    test "an open panel follows the run as it moves, without a reload", ctx do
      start_run!(%{workflow_id: ctx.workflow.id, sandbox: true}, ctx.opts)
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(ctx.workflow.id))
      open_panel(view)

      refute has_element?(view, "[data-testid=run-panel-state][data-state=succeeded]")
      assert step(view, "fetch", "[data-state=not_reached]")

      drain()

      assert has_element?(view, "[data-testid=run-panel-state][data-state=succeeded]")
      assert step(view, "fetch", "[data-state=done]")
      assert step(view, "ask", "[data-state=done]")
    end

    test "choosing a step chooses it on the canvas and reads its details for it alone", ctx do
      sandbox_run!(ctx)
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(ctx.workflow.id))
      open_panel(view)

      assert step(view, "ask", "[aria-current=true]")
      view |> element("#automation-run-panel-tab-output") |> render_click()
      assert has_element?(view, "[data-testid=run-panel-output]", "sandbox")

      html = view |> element("#automation-run-panel-step-fetch") |> render_click()
      assert html =~ "run-panel-loading"
      assert has_element?(view, "#pb-root[data-selection='node:fetch']")
      assert step(view, "fetch", "[aria-current=true]")

      render_async(view)
      assert has_element?(view, "[data-testid=run-panel-output]", "would")

      view |> element("#automation-run-panel-tab-input") |> render_click()
      assert has_element?(view, "[data-testid=run-panel-input]", "example.com")

      view |> element("#automation-run-panel-tab-log") |> render_click()
      assert has_element?(view, "[data-testid=run-panel-log-line]")
    end

    test "the settings apply through the editor's session; a wrong one is said in the panel",
         ctx do
      sandbox_run!(ctx)
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(ctx.workflow.id, step: "fetch"))
      open_panel(view)

      assert has_element?(view, "[data-testid=run-panel-settings][data-writable=true]")
      assert has_element?(view, "#automation-run-panel-settings-fetch-apply")

      view
      |> form("#automation-run-panel-settings-fetch-form")
      |> render_submit(%{"text" => ~s({"url": "https://example.com", "method": "FLY"})})

      assert has_element?(view, "[data-testid=kind-code-finding]")
      assert url(ctx.workflow) == "https://example.com"

      view
      |> form("#automation-run-panel-settings-fetch-form")
      |> render_submit(%{"text" => ~s({"url": "https://example.org"})})

      refute has_element?(view, "[data-testid=kind-code-finding]")
      assert render(view) =~ "The settings are applied."
      assert url(ctx.workflow) == "https://example.org"
      assert has_element?(view, "[data-testid=run-panel-settings]", "example.org")
    end

    test "a page that only watches reads the settings and cannot apply them", ctx do
      sandbox_run!(ctx)
      path = Routes.builder_path(ctx.workflow.id, step: "fetch")
      {:ok, first, _html} = live(ctx.conn, path)
      {:ok, second, _html} = live(ctx.conn, path)
      render(first)
      render(second)
      assert has_element?(first, "#pb-kind-watching")

      open_panel(first)

      assert has_element?(first, "[data-testid=run-panel-settings][data-writable=false]")
      assert has_element?(first, "[data-testid=run-panel-settings]", "Read only on this page.")
      refute has_element?(first, "#automation-run-panel-settings-fetch-apply")
      refute has_element?(first, "#automation-run-panel-settings-fetch-form[phx-submit]")

      open_panel(second)
      assert has_element?(second, "[data-testid=run-panel-settings][data-writable=true]")
    end
  end

  describe "the Level drawer" do
    test "shows the level, what it may do alone, the steps that ask and the history; Lower it",
         ctx do
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(ctx.workflow.id))
      render_click(view, "kind_action", %{"key" => "level"})
      render_async(view)

      assert has_element?(view, "[data-testid=builder-level][data-level='2']")
      assert unmarked(render(view)) =~ "A step can be stricter, never looser."

      assert has_element?(
               view,
               "[data-testid=builder-level-way][data-way=run]",
               words("Change it can undo")
             )

      assert has_element?(
               view,
               "[data-testid=builder-level-way][data-way=wait]",
               words("Permanent change")
             )

      assert has_element?(
               view,
               "[data-testid=builder-level-way][data-way=wait]",
               words("A step of a risk class")
             )

      assert has_element?(
               view,
               "[data-testid=builder-level-asking-step][data-step=fetch][data-way=asks]",
               words("An outside action always asks first")
             )

      assert has_element?(
               view,
               "[data-testid=builder-level-asking-step][data-step=ask][data-way=person]"
             )

      assert has_element?(
               view,
               "[data-testid=builder-level-history-entry]",
               words("Created at level 2")
             )

      assert has_element?(view, "[data-testid=builder-level-trust]", words("Open the Trust tab"))

      view |> element("[data-testid=builder-level-lower-open]") |> render_click()

      view
      |> form("[data-testid=builder-level-lower-form] form")
      |> render_submit(%{"form" => %{"level" => "1", "reason" => ""}})

      assert unmarked(render(view)) =~ "Please say why, in a few words."
      assert MishkaAutomation.get_workflow!(ctx.workflow.id, ctx.opts).level == 2

      view
      |> form("[data-testid=builder-level-lower-form] form")
      |> render_submit(%{"form" => %{"level" => "1", "reason" => "A check started to fail"}})

      assert MishkaAutomation.get_workflow!(ctx.workflow.id, ctx.opts).level == 1
      html = view |> settled() |> render()
      assert unmarked(html) =~ "The level is 1 now."
      assert unmarked(html) =~ "L1 · asks before every step"
      assert has_element?(view, "[data-testid=builder-level][data-level='1']")

      render_async(view)

      assert has_element?(
               view,
               "[data-testid=builder-level-history-entry]",
               words("Lowered from level 2 to level 1")
             )

      assert has_element?(
               view,
               "[data-testid=builder-level-history-entry]",
               words("By you: A check started to fail")
             )

      assert has_element?(view, "[data-testid=builder-level-lower]", words("already at level 1"))
      refute has_element?(view, "[data-testid=builder-level-lower-open]")
    end

    test "a builder opened again shows the level now, not the one its session began at", ctx do
      shows = fn level, chip ->
        {:ok, view, _html} =
          live(ctx.conn, Routes.builder_path(ctx.workflow.id, view: "code"))

        render_async(view)
        assert unmarked(render(view)) =~ chip
        code = ctx.workflow |> session() |> Map.fetch!(:document) |> Code.code(%{})
        assert code =~ ~s("limits")
        refute code =~ ~s("level")

        {:ok, view, _html} =
          live(ctx.conn, Routes.builder_path(ctx.workflow.id, group: "main"))

        render_async(view)
        assert unmarked(render(view)) =~ "Same as the workflow (#{level})"
      end

      shows.(2, "L2 · asks before outside or permanent steps")

      raised =
        MishkaAutomation.raise_workflow_level!(
          ctx.workflow,
          %{level: 3, until: DateTime.add(DateTime.utc_now(), 9, :day), anyway: "Launch week"},
          ctx.opts
        )

      shows.(3, "L3 · today the same as level 2")

      {:ok, _back} = RaiseBack.straight(raised.id, ctx.admin)
      shows.(2, "L2 · asks before outside or permanent steps")
    end
  end

  # The fetch step's url as the open editor's session holds it.
  defp url(workflow) do
    id = workflow.id

    session =
      Enum.find_value(EditorSessionState.tokens(), fn token ->
        case DocumentSession.fetch(token) do
          {:ok, %{resource_id: ^id} = session} -> session
          _other -> nil
        end
      end)

    settings = MishkaCmsBuilder.Graph.get(session.document, "fetch").data["settings"]
    settings["url"]
  end
end
