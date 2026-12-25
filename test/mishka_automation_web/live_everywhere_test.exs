# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.LiveEverywhereTest do
  @moduledoc """
  The lines of "live updates" (#76) that hold for every page at once: what one window does shows in
  the others with no reload, one step of a run moves every page that draws it, a page that lost its
  connection comes back right, a counter moves at most once a second, and a person who asks for less
  motion gets none.
  """
  # serve_localhost!/1 caches the master site for the node; the job queue is every test's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.NeededTool, only: [step: 3]
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Topics
  alias MishkaAutomationWeb.{Components, Live, Routes}
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCoreWeb.Live.Admin.LivePage
  alias Phoenix.LiveView.{Lifecycle, Socket}

  @root "/admin/dashboard/automation"
  @lib Path.expand("../../lib", __DIR__)

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    draft = %{
      "meta" => %{"name" => "Publish a post"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => for(key <- ~w(ask log), do: %{"key" => key, "name" => key}),
      "steps" => [
        step("ask", "approval", %{"prompt" => "Publish it?", "answered_by" => ["role:publisher"]}),
        step("log", "flow.log", %{"level" => "info", "message" => "Went on"})
      ],
      "pipes" => [%{"from" => "ask", "to" => "log", "on" => "approved"}]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts)
    run = start_run!(%{workflow_id: workflow.id}, opts)
    drain()

    master = create_user_with_permissions!(["*"])
    :ok = AdminSite.keep(master, ctx.site.id)
    {:ok, opts: opts, workflow: workflow, run: run, master: master}
  end

  defp open!(person, path) do
    {:ok, view, _html} = build_conn_for_host() |> log_in(person) |> live(path)
    render_async(view)
    view
  end

  # Each page that draws the run, with what it shows of the run while it waits and once it ended.
  defp pages(ctx) do
    row = "[data-testid=workflow-row][data-state="
    panel = "[data-testid=run-panel][data-panel="

    [
      {@root, "[data-testid=overview-waiting-card]", nil},
      {@root <> "/workflows", row <> "waiting]", row <> "healthy]"},
      {Routes.workflow_path(ctx.workflow.id), "[data-testid=workflow-banner][data-kind=waiting]",
       "[data-testid=workflow-banner][data-kind=healthy]"},
      {Routes.run_path(ctx.run.id), panel <> "waiting]", panel <> "finished]"}
    ]
  end

  defp shows!(view, selector, path) do
    render_async(view)
    assert has_element?(view, selector), "#{path} does not show #{selector}"
  end

  defp approve!(ctx) do
    view = open!(ctx.admin, Routes.run_path(ctx.run.id))
    view |> element("[data-testid=run-approve]") |> render_click()
    drain()
  end

  test "a card answered in one window moves every page of another person's, with no reload",
       ctx do
    windows =
      for {path, before, later} <- pages(ctx) do
        view = open!(ctx.master, path)
        shows!(view, before, path)
        {view, path, before, later}
      end

    approve!(ctx)

    for {view, path, before, later} <- windows do
      if later, do: shows!(view, later, path)
      refute has_element?(view, before), "#{path} still shows #{before}"
    end
  end

  test "a page that lost its connection shows what happened meanwhile once it is back", ctx do
    Process.flag(:trap_exit, true)

    for {path, before, _later} <- pages(ctx) do
      view = open!(ctx.master, path)
      shows!(view, before, path)
      ref = Process.monitor(view.pid)
      Process.exit(view.pid, :kill)
      assert_receive {:DOWN, ^ref, :process, _pid, :killed}
    end

    approve!(ctx)

    # The browser joins again with the address it had.
    for {path, before, later} <- pages(ctx) do
      view = open!(ctx.master, path)
      if later, do: shows!(view, later, path)
      refute has_element?(view, before), "#{path} still shows #{before}"
    end
  end

  # A core from Hex up to 0.0.11-alpha.2 joins the changes of a burst and takes no `every:`.
  @bare %Socket{private: %{live_temp: %{}, lifecycle: %Lifecycle{}}}
  @apart? LivePage.follow(@bare, &Live.none/1, every: 5) !=
            LivePage.follow(@bare, &Live.none/1, every: 0)

  @tag skip: not @apart? && "waits for a core on Hex whose LivePage.follow/3 takes every:"
  test "however many runs end, a page reads its counts once at once and once when the second is over",
       ctx do
    before = Application.get_env(:mishka_automation, Live)
    on_exit(fn -> Application.put_env(:mishka_automation, Live, before) end)
    Application.delete_env(:mishka_automation, Live)
    assert Live.every() == 1_000

    settled = LivePage.settled_event()
    view = open!(ctx.admin, @root)
    ref = watch_telemetry([settled])
    [topic | _more] = Topics.runs(ctx.site.id)
    ended = fn -> Phoenix.PubSub.broadcast(MishkaCmsCore.PubSub, topic, run_ended(topic)) end

    ended.()
    assert_receive {^settled, ^ref, %{changes: 1, wait: 0}, _page}

    for _run <- 1..100, do: ended.()
    assert_receive {^settled, ^ref, %{changes: 100, wait: wait}, _page}
    assert wait in 1..1_000
    render(view)
    refute_received {^settled, ^ref, _measurements, _page}
  end

  defp run_ended(topic),
    do: %Phoenix.Socket.Broadcast{topic: topic, event: "updated", payload: %{}}

  test "every page keeps its reads apart: it follows through Live, or reads through Refresh" do
    assert Live.Refresh.every() >= 1_000

    for file <- Path.wildcard(@lib <> "/mishka_automation_web/**/*.ex"),
        Path.basename(file) != "live.ex",
        code = File.read!(file),
        code =~ "|> LivePage.follow(" do
      assert code =~ "alias MishkaAutomationWeb.Live.Refresh",
             "#{Path.relative_to(file, @lib)} follows with the core's LivePage.follow/3"
    end
  end

  test "every page of the menu carries the rule that stops all motion for who asks for less",
       ctx do
    for path <- ["", "/workflows", "/runs", "/decisions", "/control", "/trust", "/settings"] do
      styles =
        ctx.admin |> open!(@root <> path) |> element("style[data-testid=automation-styles]")

      [_all, rule] = String.split(render(styles), "@media (prefers-reduced-motion: reduce)")
      assert rule =~ "*,*::before,*::after"
      assert rule =~ "animation-iteration-count:1!important"
    end
  end

  test "every motion a page names is one the styles draw" do
    styles = render_component(&Components.design_styles/1, %{})

    drawn =
      ~r/@keyframes (mk-[a-z-]+)|\.(mk-[a-z0-9-]+)/
      |> Regex.scan(styles)
      |> MapSet.new(&List.last/1)

    named =
      for file <- Path.wildcard(@lib <> "/mishka_automation_web/**/*.{ex,heex}"),
          [_all, name] <-
            Regex.scan(
              ~r/\b(mk-(?:pulse|glow|blink|caret|stripes|tick|pop|new|in|skel|late|stale|gone)(?:-[a-z])?)\b/,
              File.read!(file)
            ),
          uniq: true,
          do: name

    assert Enum.reject(named, &(&1 in drawn)) == []
  end
end
