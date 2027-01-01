# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.StepTypeFact do
  @moduledoc false
  use Phoenix.Component

  def call(%{page: "automation.step_type", kind: :fact, parts: parts} = data) do
    fact = %{key: "test_extension.owner", label: "Owner", render: {__MODULE__, :draw}}
    {:reply, %{data | parts: parts ++ [fact]}}
  end

  def call(%{page: "automation.step_type", kind: :tab, parts: parts} = data) do
    tab = %{
      key: "test_extension.examples",
      label: "Examples",
      order: 50,
      render: {__MODULE__, :tab}
    }

    {:reply, %{data | parts: parts ++ [tab]}}
  end

  def call(data), do: {:reply, data}

  def draw(assigns), do: ~H(<div data-testid="owner-fact">{@record.key} belongs to ops</div>)
  def tab(assigns), do: ~H(<p data-testid="examples-tab">Examples of {@record.label}</p>)
end

defmodule MishkaAutomationWeb.StepTypePageTest do
  @moduledoc """
  One step type (#63): its head, four numbers and four tabs in the address; its form's fields as
  its shape says; "Try its form" checks and saves nothing, and "Run it once in the sandbox" runs
  its step once and shows what it found; turning it off asks why, hides it and is undone; a
  missing step type opens as one, with no buttons; another extension adds a fact and a tab.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node; one
  # test registers a page parts plugin, and Req.Test's stub is shared with the engine's job process.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Leaving, only: [assert_close_asks: 2]
  import MishkaCmsCore.Test.Admin
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.StepType
  alias MishkaAutomation.StepType.Page.{Fields, TryRun}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Test.Installer
  alias MishkaCmsCoreWeb.Live.Admin.PageParts

  @root "/admin/dashboard/automation/library/steps"
  @public "https://93.184.215.14"

  setup :end_tries
  setup :serve_localhost!
  setup :set_req_test_to_shared

  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    opts = [actor: admin, tenant: site.id]

    workflow =
      create_workflow!(
        %{
          project_id: project.id,
          draft: draft("Weekly digest", "http", %{"url" => "https://example.com"})
        },
        opts
      )

    conn = narrow_conn(site, ["admin:dashboard:automation:*"])
    %{workflow: workflow, opts: opts, site_conn: conn}
  end

  defp draft(name, type, settings) do
    %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "fetch",
          "group" => "main",
          "type" => type,
          "name" => "Fetch",
          "settings" => settings
        }
      ]
    }
  end

  test "a step type's head, numbers and tabs, each tab in the address", ctx do
    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/http")

    assert has_element?(view, "h1", "Call a web address")
    assert has_element?(view, "[data-testid=step-type-state]", "Outside action")
    assert has_element?(view, "[data-testid=step-type-key]", "http")
    assert has_element?(view, "[data-testid=step-type-shelf]", "Actions")

    {:ok, email, _html} = live(ctx.site_conn, "#{@root}/cms.send_email")
    assert has_element?(email, "[data-testid=step-type-shelf]", "Messages")

    for key <- ~w(try turn_off new_workflow),
        do: assert(has_element?(view, "[data-testid=step-type-header-#{key}]"))

    refute has_element?(view, "[data-testid=step-type-header-turn_on]")
    assert render_async(view) =~ "step-type-numbers"
    assert has_element?(view, "[data-testid=step-type-used-by]", "1")

    for tab <- ~w(overview form used runs hooks),
        do: assert(has_element?(view, "[data-testid=record-tabs-#{tab}]"))

    assert has_element?(view, "[data-testid=fact-plugin]", "Automation")
    refute has_element?(view, "[data-testid=fact-plugin]", "mishka_automation")
    assert has_element?(view, "[data-testid=step-type-output] pre", "status")

    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/http?tab=nope")
    assert has_element?(view, "[data-testid=step-type-overview]")
  end

  test "every installed step type's page opens, an optional field's choices drawn one by one",
       ctx do
    for module <- MishkaAutomation.Plugins.all(:step_types) do
      key = MishkaAutomation.Plugins.key(module)
      {:ok, view, _html} = live(ctx.site_conn, Routes.step_type_path(key))
      assert has_element?(view, "[data-testid=step-type-key]", key)
    end

    {:ok, view, _html} = live(ctx.site_conn, Routes.step_type_path("ai.generate"))
    effort = view |> element("[name$='[effort]']") |> render()
    for choice <- ~w(low medium high max), do: assert(effort =~ ~s(value="#{choice}"))
  end

  test "Runs today counts up while the page is open, one read for a burst of changes", ctx do
    workflow =
      %{project_id: ctx.project.id, draft: draft("Pause", "delay", %{"seconds" => 60})}
      |> published_workflow!(ctx.opts)

    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/delay")
    render_async(view)
    assert has_element?(view, "[data-testid=step-type-runs-today]", "0")

    ref =
      watch_telemetry([
        MishkaAutomation.StepType.Page.Numbers.event()
      ])

    start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()

    assert_receive {[:mishka_cms, :automation_step_type, :numbers], ^ref, %{runs_today: 1},
                    %{key: "delay"}}

    render_async(view)
    assert has_element?(view, "[data-testid=step-type-runs-today]", "1")
  end

  test "Recent runs lists the steps of the type the site's runs made, each opening its run",
       ctx do
    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/delay?tab=runs")
    render_async(view)
    assert has_element?(view, "[id^=step-type-runs-]", "No run used it yet.")

    workflow =
      %{project_id: ctx.project.id, draft: draft("Pause", "delay", %{"seconds" => 60})}
      |> published_workflow!(ctx.opts)

    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()

    other = create_site!()

    other_admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    other_opts = [actor: other_admin, tenant: other.id]
    project = create_project!(%{name: "Elsewhere"}, other_opts)

    %{project_id: project.id, draft: draft("There", "delay", %{"seconds" => 60})}
    |> published_workflow!(other_opts)
    |> then(&start_run!(%{workflow_id: &1.id}, other_opts))

    drain()

    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/delay?tab=runs")
    render_async(view)

    assert [_one] = runs(view)
    assert has_element?(view, "[data-testid=step-type-run]", "##{run.number}")
    assert has_element?(view, "[id^=step-type-runs-]", "Pause")
    assert has_element?(view, ~s([id^=step-type-runs-] a[href="#{Routes.run_path(run.id)}"]))
    refute render(view) =~ "There"
  end

  test "Recent runs takes a new step of its type while the page is open, and only of its type",
       ctx do
    {:ok, delay_view, _html} = live(ctx.site_conn, "#{@root}/delay?tab=runs")
    {:ok, http_view, _html} = live(ctx.site_conn, "#{@root}/http?tab=runs")
    render_async(delay_view)
    render_async(http_view)
    assert runs(delay_view) == []

    workflow =
      %{project_id: ctx.project.id, draft: draft("Pause", "delay", %{"seconds" => 60})}
      |> published_workflow!(ctx.opts)

    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()
    render_async(delay_view)
    render_async(http_view)

    assert [_one] = runs(delay_view)
    assert has_element?(delay_view, "[data-testid=step-type-run]", "##{run.number}")
    assert runs(http_view) == []
  end

  test "Recent runs reads a page of twenty and the next page on Load more", ctx do
    workflow =
      %{project_id: ctx.project.id, draft: draft("Pause", "delay", %{"seconds" => 60})}
      |> published_workflow!(ctx.opts)

    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()

    for n <- 1..21, do: insert_step_run!(ctx.site, run, "older_#{n}", n)

    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/delay?tab=runs")
    render_async(view)
    assert length(runs(view)) == 20
    assert has_element?(view, "[data-testid=step-type-run-took]", "—")

    view |> element("[id^=step-type-runs-] button", "Load More") |> render_click()
    render_async(view)
    assert length(runs(view)) == 22
    refute has_element?(view, "[id^=step-type-runs-] button", "Load More")
  end

  test "Recent runs and Used by are read by the library area alone", ctx do
    workflow =
      %{project_id: ctx.project.id, draft: draft("Pause", "delay", %{"seconds" => 60})}
      |> published_workflow!(ctx.opts)

    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()

    conn = narrow_conn(ctx.site, ["admin:dashboard:automation:library"])

    {:ok, view, _html} = live(conn, "#{@root}/delay?tab=runs")
    render_async(view)
    assert has_element?(view, ~s([id^=step-type-runs-] a[href="#{Routes.run_path(run.id)}"]))
  end

  describe "a master on All sites" do
    setup do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      %{master_conn: log_in(build_conn_for_host(), master)}
    end

    test "sees every site's workflows and runs of it, each with its site, and filters by Site",
         ctx do
      there = automation_site(%{})
      by = [actor: there.admin, tenant: there.site.id]
      names = Enum.sort([ctx.site.name, there.site.name])

      for {opts, project} <- [{ctx.opts, ctx.project}, {by, there.project}] do
        workflow =
          published_workflow!(
            %{project_id: project.id, draft: draft("Pause", "delay", %{"seconds" => 60})},
            opts
          )

        start_run!(%{workflow_id: workflow.id}, opts)
      end

      drain()

      for {tab, label} <- [{"used", "step-type-used-site"}, {"runs", "step-type-run-site"}] do
        {:ok, view, _html} = live(ctx.master_conn, "#{@root}/delay?tab=#{tab}")
        settled(view)

        assert sites(view, label) == names

        view
        |> element("[id^=search-select-step-type-#{tab}][id$=-site]")
        |> render_hook("relation_select", %{
          "filter" => "site",
          "id" => there.site.id,
          "label" => there.site.name
        })

        settled(view)
        assert sites(view, label) == [there.site.name]
      end
    end

    defp sites(view, label) do
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=#{label}]")
      |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
      |> Enum.uniq()
      |> Enum.sort()
    end
  end

  test "Used by pages twenty workflows at a time, each opening its workflow", ctx do
    for n <- 1..20 do
      create_workflow!(
        %{
          project_id: ctx.project.id,
          draft: draft("Digest #{n}", "http", %{"url" => "https://example.com"})
        },
        ctx.opts
      )
    end

    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/http?tab=used")
    render_async(view)
    assert length(used(view)) == 20

    view |> element("[id^=step-type-used-] button", "Load More") |> render_click()
    render_async(view)
    assert length(used(view)) == 21

    assert has_element?(
             view,
             ~s([id^=step-type-used-] a[href="#{Routes.workflow_path(ctx.workflow.id)}"])
           )
  end

  defp insert_step_run!(site, run, key, minutes_ago) do
    MishkaAutomation.Repo.query!(
      """
      INSERT INTO mishka_automation_step_runs
        (id, site_id, run_id, step_id, type, visit, attempt, key, execution_id, state, inserted_at)
      VALUES (gen_random_uuid(), $1, $2, $3, 'delay', 1, 1, $3, $3, 'succeeded',
        (now() AT TIME ZONE 'UTC') - make_interval(mins => $4))
      """,
      [Ecto.UUID.dump!(site.id), Ecto.UUID.dump!(run.id), key, minutes_ago]
    )
  end

  defp runs(view), do: testids(view, "step-type-run")
  defp used(view), do: testids(view, "step-type-used-row")

  defp testids(view, testid) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=#{testid}]")
    |> Enum.to_list()
  end

  test "its form's Connection field lists the site's connections, as Try its form does", ctx do
    {:ok, _api} =
      MishkaAutomation.create_connection(
        %{
          name: "Warehouse API",
          kind: "api_key",
          base_url: "https://api.shipping.example",
          secret: "a-long-secret-1"
        },
        ctx.opts
      )

    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/http?tab=form")

    assert has_element?(view, "[id^=step-type-fields-]", "Warehouse API")
  end

  test "its form lists every field of its shape; Used by and Hooks read theirs", ctx do
    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/http")
    {:ok, http} = MishkaAutomation.plugin(:step_types, "http")
    fields = Fields.rows(http)

    view |> element("[data-testid=record-tabs-form]") |> render_click()
    assert_patch(view, "#{@root}/http?tab=form")
    assert fields != []
    assert view |> render() |> count("data-testid=\"step-type-field\"") == length(fields)
    assert has_element?(view, "[data-testid=record-tabs-form-count]", words("#{length(fields)}"))
    assert has_element?(view, "[id^=step-type-fields-]", words("From 100 to 60,000"))
    assert has_element?(view, "[id^=step-type-fields-]", words("At most 20 items"))
    refute unmarked(render(view)) =~ "By default %{}"

    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/http?tab=used")
    render_async(view)
    assert has_element?(view, "[data-testid=step-type-used-row]", words("Weekly digest"))

    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/http?tab=hooks")
    assert has_element?(view, "[data-testid=step-type-place-before]", words("4 hooks"))

    view
    |> element(~s|[id^=step-type-hooks-] [data-role="gervaz-row-button"]|, "Call a web address")
    |> render_click()

    assert has_element?(view, "[data-testid=step-type-hook-can]", words("It is the step"))
    assert has_element?(view, "[data-testid=step-type-hook-note]")

    assert has_element?(
             view,
             ~s([data-testid=step-type-hook-plugin][href="#{MishkaAutomationWeb.Routes.plugin_path("mishka_automation")}"])
           )
  end

  test "Comes from the plugin links to the plugin, and Needs a connection to the connections",
       ctx do
    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/http")

    assert has_element?(
             view,
             ~s([data-testid=fact-plugin] a[href="#{MishkaAutomationWeb.Routes.plugin_path("mishka_automation")}"])
           )

    assert has_element?(view, "[data-testid=fact-connection]", "API key")

    assert has_element?(
             view,
             ~s([data-testid=step-type-connection-link][href="#{MishkaAutomationWeb.Routes.settings_path("connections")}"])
           )

    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/delay")
    refute has_element?(view, "[data-testid=fact-connection]")
  end

  test "a default with braces is drawn as it is on its form, with no message warning", ctx do
    # The host's backend reads every gervaz label as MessageFormat 2, as the CMS does.
    Application.put_env(:mishka_gervaz, :gettext_backend, MishkaCmsCore.Gettext)
    on_exit(fn -> Application.delete_env(:mishka_gervaz, :gettext_backend) end)

    {html, log} =
      ExUnit.CaptureLog.with_log([level: :warning], fn ->
        {:ok, view, _html} = live(ctx.site_conn, "#{@root}/http?tab=form")
        render(view)
      end)

    assert log == ""

    assert ["{}"] =
             html
             |> LazyHTML.from_fragment()
             |> LazyHTML.query("[name='form[settings][headers]']")
             |> LazyHTML.attribute("placeholder")
  end

  test "Try its form checks the output name and the settings, and saves nothing", ctx do
    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/http")
    view |> element("[data-testid=step-type-header-try]") |> render_click()

    form = "#step-type-try-form-1-form"

    view |> element(form) |> render_change(%{"form" => %{"name" => "Fetch the page"}})
    assert_close_asks(view, "step-type-try-window")

    html =
      view
      |> element(form)
      |> render_submit(%{
        "form" => %{"name" => "Fetch", "output" => "Bad Name", "settings" => %{"url" => ""}}
      })

    assert html =~ "Small letters, digits and _ only"
    refute html =~ "The form is complete"

    view
    |> element(form)
    |> render_submit(%{
      "form" => %{
        "name" => "Fetch",
        "output" => "page",
        "on_fail" => "retry",
        "settings" => %{"url" => "https://example.com", "method" => "GET"}
      }
    })

    assert render(settled(view)) =~
             "The form is complete. In the builder this would be saved on the step."

    assert MishkaAutomation.get_workflow!(ctx.workflow.id, ctx.opts).draft == ctx.workflow.draft
  end

  test "Try its form says each refused setting under its own input, in words", ctx do
    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/health_check")
    view |> element("[data-testid=step-type-header-try]") |> render_click()
    form = "#step-type-try-form-1-form"

    view
    |> element(form)
    |> render_submit(%{
      "form" => %{"name" => "Ping", "output" => "ping", "settings" => %{"max_latency_ms" => "5"}}
    })

    under = fn key ->
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(~s|div:has(> label[for="step-type-try-form-1-form_settings_#{key}"]) p|)
      |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.trim()))
    end

    assert under.("url") == ["Give the address, or the path of the data that holds it."]

    view
    |> element(form)
    |> render_submit(%{
      "form" => %{
        "name" => "Ping",
        "output" => "ping",
        "settings" => %{"url" => "https://example.com", "max_latency_ms" => "5"}
      }
    })

    assert under.("url") == []
    assert under.("max_latency_ms") == ["Slowest answer allowed (ms) must be from 10 to 60,000"]
    refute unmarked(render(view)) =~ "you have sent"
  end

  describe "Run it once in the sandbox" do
    setup do
      stub_net(&Plug.Conn.send_resp(&1, 200, "ok"))
      :ok
    end

    defp open_try(conn, key) do
      {:ok, view, _html} = live(conn, "#{@root}/#{key}")
      view |> element("[data-testid=step-type-header-try]") |> render_click()
      view
    end

    defp run_it(view, values) do
      view
      |> form("#step-type-try-form-1-form", %{"form" => values})
      |> put_submitter("[data-testid=step-type-try-run]")
      |> render_submit()

      view |> settled() |> render()
    end

    @ping %{"name" => "Ping", "output" => "ping", "settings" => %{"url" => @public}}

    test "a check of an address inside the network says why it got no answer", ctx do
      view = open_try(ctx.site_conn, "health_check")
      run_it(view, put_in(@ping, ["settings", "url"], "http://localhost:4030/"))
      drain()

      assert has_element?(view, "[data-testid=step-type-try-step]", "unhealthy")
      assert has_element?(view, "[data-testid=step-type-try-detail]", "inside this network")
    end

    test "a site admin runs the step on the site and sees what it found, with its run", ctx do
      ref = watch_telemetry([TryRun.events().tried])
      view = open_try(ctx.site_conn, "health_check")

      assert has_element?(view, "[data-testid=step-type-try-note]", words("only written down"))
      run_it(view, @ping)

      assert_receive {[:mishka_cms, :automation_step_type, :tried], ^ref, _measurements,
                      %{step_type: "health_check", workflow_id: workflow_id, run_id: run_id}}

      assert has_element?(view, "[data-testid=step-type-try-result][data-state=running]")
      drain()

      assert has_element?(view, "[data-testid=step-type-try-result][data-state=ok]")
      assert has_element?(view, "[data-testid=step-type-try-state]", words("Finished well"))
      assert has_element?(view, "[data-testid=step-type-try-step]", words("healthy"))
      assert has_element?(view, "[data-testid=step-type-try-detail]", words("Status 200 in"))

      path = MishkaAutomationWeb.Routes.run_path(run_id, step: "ping")

      assert has_element?(
               view,
               ~s([data-testid=step-type-try-open-run][target=_blank][href="#{path}"])
             )

      assert has_element?(view, ~s(input[name="form[settings][url]"][value="#{@public}"]))

      run = MishkaAutomation.get_run!(run_id, ctx.opts)
      assert run.sandbox

      workflow = MishkaAutomation.get_workflow!(workflow_id, ctx.opts)
      assert workflow.template_try
      assert [%{"id" => "ping", "type" => "health_check"}] = workflow.draft["steps"]

      listed = Ash.read!(MishkaAutomation.Workflow, Keyword.put(ctx.opts, :action, :lanes))
      refute Enum.any?(listed, &(&1.id == workflow_id))

      holding =
        MishkaAutomation.Workflow
        |> Ash.Query.for_read(:holding_step_type, %{key: "health_check"}, ctx.opts)
        |> Ash.read!(ctx.opts)

      refute Enum.any?(holding, &(&1.id == workflow_id))

      {:ok, run_view, _html} = live(ctx.site_conn, path)
      assert has_element?(run_view, "[data-testid=run-record-head]", words("Ping"))
      assert has_element?(run_view, "[data-testid=run-log]")
    end

    test "a step with an outside effect is only written down, not done", ctx do
      test_pid = self()

      stub_net(fn conn ->
        send(test_pid, :called)
        Plug.Conn.send_resp(conn, 200, "ok")
      end)

      view = open_try(ctx.site_conn, "http")

      run_it(view, %{
        "name" => "Tell",
        "output" => "tell",
        "settings" => %{"url" => @public, "method" => "POST"}
      })

      drain()

      assert has_element?(
               view,
               "[data-testid=step-type-try-step]",
               words("written down, not done")
             )

      assert has_element?(view, "[data-testid=step-type-try-detail]", words("It would send POST"))
      refute_received :called
    end

    test "a second run drops the try before it", ctx do
      ref = watch_telemetry([TryRun.events().tried])
      view = open_try(ctx.site_conn, "health_check")

      run_it(view, @ping)
      assert_receive {_event, ^ref, _measurements, %{workflow_id: first}}
      run_it(view, @ping)
      assert_receive {_event, ^ref, _measurements, %{workflow_id: second}}

      assert first != second
      assert {:error, _gone} = MishkaAutomation.get_workflow(first, ctx.opts)
      assert {:ok, _kept} = MishkaAutomation.get_workflow(second, ctx.opts)
    end

    test "a try ends with its page, and its run with it", ctx do
      %{dropped: dropped} = MishkaAutomation.Template.Page.Try.events()
      ref = watch_telemetry([TryRun.events().tried, dropped])
      view = open_try(ctx.site_conn, "health_check")
      run_it(view, @ping)
      assert_receive {_event, ^ref, _measurements, %{workflow_id: id, run_id: run_id}}

      GenServer.stop(view.pid)
      assert_receive {^dropped, ^ref, _measurements, %{workflow_id: ^id}}
      assert {:error, _gone} = MishkaAutomation.get_run(run_id, ctx.opts)
    end

    test "a refused form says why under its fields and never runs", ctx do
      ref = watch_telemetry([TryRun.events().tried])
      view = open_try(ctx.site_conn, "health_check")

      html = run_it(view, %{"name" => "Ping", "output" => "Bad Name", "settings" => %{}})

      assert html =~ "Small letters, digits and _ only"
      refute has_element?(view, "[data-testid=step-type-try-result]")
      refute_received {_event, ^ref, _measurements, _metadata}

      assert [ctx.workflow.id] ==
               Enum.map(MishkaAutomation.list_workflows!(ctx.opts), & &1.id)
    end

    test "a person who may not make workflows is told so in a sentence", ctx do
      conn = narrow_conn(ctx.site, ["admin:dashboard:automation:library"])
      view = open_try(conn, "health_check")

      run_it(view, @ping)

      assert has_element?(
               view,
               "[data-testid=step-type-try-refused]",
               "You may not make workflows on this site, so it cannot run here."
             )

      refute has_element?(view, "[data-testid=step-type-try-result]")
    end

    test "a person with no role to add a workflow is told who can give them one, and nothing runs",
         ctx do
      conn =
        narrow_conn(ctx.site, [
          "admin:dashboard:automation:library",
          "admin:dashboard:automation:workflow"
        ])

      view = open_try(conn, "health_check")

      run_it(view, @ping)

      assert has_element?(
               view,
               "[data-testid=step-type-try-refused]",
               "Someone who manages its projects can add you to one as an editor."
             )

      refute has_element?(view, "[data-testid=step-type-try-result]")
    end

    test "a master on All sites picks the site it runs on in the window", ctx do
      master = create_admin("step-type-try@example.com")
      view = open_try(log_in(build_conn_for_host(), master), "health_check")
      refute has_element?(view, "[data-testid=step-type-try-run][disabled]")

      view
      |> element("[id^=search-select-step-type-try][id$=-site_id]")
      |> render_hook("relation_select", %{
        "filter" => "site_id",
        "id" => ctx.site.id,
        "label" => ctx.site.name
      })

      run_it(view, @ping)
      refute has_element?(view, "[data-testid=step-type-try-refused]")
    end
  end

  test "turning it off asks why, hides it, and Undo brings it back", ctx do
    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/http")
    view |> element("[data-testid=step-type-header-turn_off]") |> render_click()

    assert unmarked(render(view)) =~ ~s(Turn off &quot;Call a web address&quot; on this site?)

    view |> element("[data-role=admin-question] form") |> render_submit(%{"reason" => ""})
    assert unmarked(render(view)) =~ "Please say why"

    view
    |> element("[data-role=admin-question] form")
    |> render_submit(%{"reason" => "No outside calls"})

    assert has_element?(view, "[data-testid=step-type-off]", words("No outside calls"))
    assert has_element?(view, "[data-testid=step-type-state]", words("Turned off"))
    assert has_element?(view, "[data-testid=step-type-header-turn_on]")
    assert "http" in StepType.off_keys(ctx.site.id)

    send(view.pid, {:toast_undo, {:turn_on, ["http"]}})
    assert has_element?(view, "[data-testid=step-type-state]", words("Outside action"))
    refute "http" in StepType.off_keys(ctx.site.id)
  end

  test "off with its plugin, it names the plugin and leads to it, and offers no switch of its own",
       ctx do
    MishkaCmsCore.Settings.put(Installed.off_key(), %{Coding.plugin() => true},
      site_id: ctx.site.id
    )

    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/agent.session")

    assert has_element?(view, "[data-testid=step-type-state]", words("Turned off"))

    assert has_element?(
             view,
             "[data-testid=step-type-plugin-off]",
             words("with its plugin, Coding agents")
           )

    assert has_element?(
             view,
             ~s([data-testid=step-type-off-plugin][href="#{Routes.plugin_path(Coding.plugin())}"])
           )

    refute has_element?(view, "[data-testid=step-type-header-turn_on]")
    refute has_element?(view, "[data-testid=step-type-header-turn_off]")
  end

  test "turned off in another tab, the open page says so without a reload", ctx do
    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/http")
    render_async(view)
    refute has_element?(view, "[data-testid=step-type-off]")

    MishkaAutomation.turn_step_type_off!("delay", "Not this one", ctx.opts)
    settled(view)
    refute has_element?(view, "[data-testid=step-type-off]")

    MishkaAutomation.turn_step_type_off!("http", "No outside calls", ctx.opts)
    settled(view)

    assert has_element?(view, "[data-testid=step-type-off]", words("No outside calls"))
    assert has_element?(view, "[data-testid=step-type-state]", words("Turned off"))
  end

  test "a workflow that starts using it joins Used by without a reload", ctx do
    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/http?tab=used")
    render_async(view)
    assert length(used(view)) == 1

    create_workflow!(
      %{
        project_id: ctx.project.id,
        draft: draft("Second digest", "http", %{"url" => "https://example.com"})
      },
      ctx.opts
    )

    settled(view)
    assert length(used(view)) == 2
  end

  test "a hook added for its runs joins Hooks without a reload", ctx do
    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/http?tab=hooks")
    render_async(view)
    hook = ~s|[id^=step-type-hooks-] [data-role="gervaz-row-button"]|
    refute has_element?(view, hook, "MishkaAutomation.Test.Hooks.Tools")

    Installer.register!(
      MishkaAutomation.Test.Hooks.Tools,
      MishkaAutomation.Events.step_before_run()
    )

    settled(view)

    assert has_element?(view, hook, "MishkaAutomation.Test.Hooks.Tools")
  end

  test "a reason the switch refuses says its sentence in the toast, never \"Validation failed\"",
       ctx do
    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/http")
    view |> element("[data-testid=step-type-header-turn_off]") |> render_click()

    view
    |> element("[data-role=admin-question] form")
    |> render_submit(%{"reason" => String.duplicate("a", 501)})

    toast = view |> element("[data-role=gervaz-toast][data-tone=error]") |> render()
    refute toast =~ "Validation failed"
    assert toast =~ "Reason"
    refute "http" in StepType.off_keys(ctx.site.id)
  end

  test "a missing step type opens as one, with no buttons and no form", ctx do
    create_workflow!(
      %{project_id: ctx.project.id, draft: draft("Titles", "seo.titles", %{})},
      ctx.opts
    )

    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/seo.titles")

    assert has_element?(view, "[data-testid=step-type-state]", "Missing")
    assert has_element?(view, "[data-testid=step-type-missing]", "1 workflow uses it")

    assert has_element?(
             view,
             ~s([data-testid=step-type-missing-plugin][href="#{MishkaAutomationWeb.Routes.plugin_path("seo")}"])
           )

    refute has_element?(view, "[data-testid^=step-type-header-]")

    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/seo.titles?tab=form")
    assert has_element?(view, "[data-testid=step-type-no-form]", "There is no form yet")

    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/seo.titles?tab=used")
    render_async(view)
    assert has_element?(view, "[data-testid=step-type-used-state]", "Cannot publish")
  end

  test "another extension adds a fact and a tab", ctx do
    Installer.register!(MishkaAutomation.Test.StepTypeFact, PageParts.event())

    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/delay")
    assert has_element?(view, "[data-testid=owner-fact]", "delay belongs to ops")

    {:ok, view, _html} = live(ctx.site_conn, "#{@root}/delay?tab=test_extension.examples")
    assert has_element?(view, "[data-testid=examples-tab]", "Examples of Wait")
  end

  defp count(html, needle), do: html |> String.split(needle) |> length() |> Kernel.-(1)
end
