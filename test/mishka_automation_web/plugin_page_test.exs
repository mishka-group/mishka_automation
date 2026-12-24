# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PluginPageTest do
  @moduledoc """
  One plugin's page (#74): its Used by tab lists only the workflows that hold what the plugin adds,
  each with how many of its steps are the plugin's, one site's for a site admin and every site's,
  named with their site, for a master on All sites, searched by name and a page at a time; its
  event words come from `MishkaAutomation.Events`; a plugin the workflows still name but that is
  no longer installed shows as not installed. An installed plugin shows the settings it declares,
  saved per site and read back by the plugin; an event row opens a drawer with the hook's code;
  the page follows a switch made in another tab.
  """
  # `plug_in/3` rebuilds a global event, and serve_localhost!/1 caches the master site for the
  # whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  import ExUnit.CaptureLog

  alias MishkaAutomation.{Events, Plugins}
  alias MishkaAutomation.Settings.{Installed, PluginSettings, SiteLimits}
  alias MishkaAutomation.Test.Factory
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Plugin
  alias MishkaAutomationWeb.Routes

  @package "test"

  defmodule DeclaresSettings do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "automation:plugin:settings", initial: %{priority: 50}

    @impl true
    def call(%{settings: settings} = data) do
      fields = [
        %{
          name: "batch",
          type: :number,
          label: "Items in one batch",
          min: 1,
          max: 500,
          default: 50
        },
        %{name: "loud", type: :toggle, label: "Tell the owner", default: false},
        %{name: "broken"}
      ]

      {:reply, %{data | settings: Map.put(settings, "test", fields)}}
    end
  end

  setup :serve_localhost!

  setup %{site: site} do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps, %{extension: :test})
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = Factory.create_project!(actor: admin, tenant: site.id)

    %{
      admin: admin,
      project: project,
      site_conn: log_in(build_conn_for_host(), admin)
    }
  end

  defp workflow!(name, types, %{admin: admin, project: project}) do
    steps =
      for {type, at} <- Enum.with_index(types) do
        %{"id" => "s#{at}", "type" => type, "name" => "s#{at}", "group" => "a"}
      end

    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "a", "name" => "a"}],
      "steps" => steps
    }

    Factory.create_workflow!(%{project_id: project.id, draft: draft},
      actor: admin,
      tenant: admin.site_id
    )
  end

  defp shop!(ctx) do
    shop = create_site!(name: "shop", host: "shop.localhost", active: true)
    cache_site(shop)
    keeper = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: shop.id)
    project = Factory.create_project!(actor: keeper, tenant: shop.id)
    Map.merge(ctx, %{shop: shop, admin: keeper, project: project})
  end

  defp used_tab(conn, id, query \\ %{}) do
    path = Routes.plugin_path(id, "used") <> "&" <> URI.encode_query(query)
    {:ok, view, _html} = open(conn, path)
    render_async(view)
    view
  end

  describe "Used by" do
    test "lists only this site's workflows that hold the plugin's step types, with their step count",
         ctx do
      workflow!("Nightly sync", ["test.work", "test.work", "delay"], ctx)
      workflow!("Plain", ["delay"], ctx)
      workflow!("Shop sync", ["test.work"], shop!(ctx))

      view = used_tab(ctx.site_conn, @package)

      assert has_element?(view, "[data-testid=plugin-used-row]", "Nightly sync")
      assert has_element?(view, "[data-testid=plugin-used-row]", "2 steps")
      refute has_element?(view, "[data-testid=plugin-used-row]", "Plain")
      refute has_element?(view, "[data-testid=plugin-used-row]", "Shop sync")
      refute has_element?(view, "[data-testid=plugin-used-site]")
      assert has_element?(view, "[data-testid=plugin-stats]", "1")

      stats =
        view |> element("[data-testid=plugin-stats]") |> render() |> LazyHTML.from_fragment()

      said = ~r/It adds\s*(\d+)\s*(kinds? of parts?)/
      assert [_all, count, words] = Regex.run(said, LazyHTML.text(stats))
      assert words == if(count == "1", do: "kind of part", else: "kinds of parts")
    end

    test "a master on All sites sees every site's workflows that use it, named with their site",
         ctx do
      workflow!("Nightly sync", ["test.work"], ctx)
      workflow!("Shop sync", ["test.work"], shop!(ctx))

      view = used_tab(ctx.conn, @package)

      assert has_element?(view, "[data-testid=plugin-used-row]", "Nightly sync")
      assert has_element?(view, "[data-testid=plugin-used-row]", "Shop sync")
      assert has_element?(view, "[data-testid=plugin-used-site]", "shop")
      assert has_element?(view, "[data-testid=plugin-used-site]", ctx.site.name)
    end

    test "is searched by name and read a page at a time", ctx do
      for at <- 1..21, do: workflow!("Sync #{at}", ["test.work"], ctx)
      workflow!("Nightly report", ["test.work"], ctx)

      view = used_tab(ctx.site_conn, @package)
      assert view |> element("[data-testid=plugin-used-row]") |> has_element?()
      assert render(view) |> count_rows() == 20
      assert has_element?(view, "[data-testid=plugin-used-foot]", words("1–20 of 22"))

      view |> element("[data-testid=plugin-used-next]") |> render_click()
      render_async(view)
      assert render(view) |> count_rows() == 2

      view = used_tab(ctx.site_conn, @package, %{"q" => "nightly"})
      assert render(view) |> count_rows() == 1
      assert has_element?(view, "[data-testid=plugin-used-row]", words("Nightly report"))
    end

    test "its page is read in two queries, whatever the number of workflows", ctx do
      for at <- 1..3, do: workflow!("Sync #{at}", ["test.work"], ctx)
      plugin = Installed.fetch(@package, ctx.site.id)

      {{:ok, %{workflows: workflows, count: 3}}, tables} =
        queries(fn -> Installed.used_by(plugin, ctx.site.id) end)

      assert [_, _, _] = workflows
      assert Enum.all?(workflows, &(&1.plugin_step_count == 1))
      assert [_, _] = tables

      {{:ok, %{count: 3}}, tables} = queries(fn -> Installed.used_by(plugin, nil) end)
      assert [_, _] = tables
    end

    test "the engine is used by every workflow of the site, each with its steps", ctx do
      workflow!("Nightly sync", ["test.work", "delay"], ctx)
      workflow!("Shop sync", ["delay"], shop!(ctx))

      view = used_tab(ctx.site_conn, Installed.core())
      assert has_element?(view, "[data-testid=plugin-used-row]", "Nightly sync")
      assert has_element?(view, "[data-testid=plugin-used-row]", "2 steps and its trigger")
      refute has_element?(view, "[data-testid=plugin-used-row]", "Shop sync")
    end
  end

  describe "event words" do
    test "every event Automation offers has its own words, read from its name" do
      events =
        for {name, 0} <- Events.__info__(:functions),
            not String.ends_with?(to_string(name), "_page"),
            do: apply(Events, name, [])

      assert Events.step_types() in events
      kind_events = Enum.map(Plugins.kinds(), &Plugins.event/1)

      # The words of an event nobody described, and of a kind nobody described.
      shared = [Plugin.event_text("no:such:event"), "adds parts of a kind"]

      assert [] ==
               for(
                 event <- Enum.uniq(events ++ kind_events),
                 Plugin.event_text(event) in shared,
                 do: event
               )
    end

    test "a plugin on the step types event says it adds step types", ctx do
      {:ok, view, _html} = open(ctx.site_conn, Routes.plugin_path(@package, "events"))
      assert has_element?(view, "[data-testid=plugin-event]", Events.step_types())
      assert has_element?(view, "[data-testid=plugin-event]", "adds step types")
    end
  end

  describe "reading" do
    test "it shows a skeleton first, and a failed read says so with Try again, which reads it again",
         ctx do
      workflow!("Old import", ["gone_pkg.fetch"], ctx)
      {:ok, view, html} = live(ctx.site_conn, Routes.plugin_path("gone_pkg"))
      assert html =~ "plugin-read-loading"
      render_async(view)
      assert has_element?(view, "[data-testid=plugin-state]")

      ref = watch_telemetry([MishkaAutomationWeb.PageRead.failed_event()])
      rename!("mishka_automation_workflows", "mishka_automation_workflows_gone")

      log =
        capture_log(fn ->
          {:ok, failed, _html} = live(ctx.site_conn, Routes.plugin_path("gone_pkg"))
          render_async(failed)
          send(self(), {:view, failed})
        end)

      assert_received {:view, failed}
      assert log =~ "could not read its plugin_read"
      assert_received {_event, ^ref, %{count: 1}, %{page: Plugin, part: :plugin_read}}
      assert has_element?(failed, "[data-testid=plugin-read-error]", "could not be read")
      refute has_element?(failed, "[data-testid=plugin-state]")

      rename!("mishka_automation_workflows_gone", "mishka_automation_workflows")
      failed |> element("[data-testid=plugin-read-retry]") |> render_click()
      render_async(failed)

      refute has_element?(failed, "[data-testid=plugin-read-error]")
      assert has_element?(failed, "[data-testid=plugin-state]")
    end
  end

  describe "not installed" do
    test "a plugin the workflows still name shows as not installed, with what uses it", ctx do
      workflow!("Old import", ["gone_pkg.fetch", "gone_pkg.fetch"], ctx)

      {:ok, view, _html} = open(ctx.site_conn, Routes.plugin_path("gone_pkg"))
      assert has_element?(view, "[data-testid=plugin-state]", "Not installed")
      assert has_element?(view, "[data-testid=plugin-missing]")
      assert has_element?(view, "[data-testid=plugin-adds]", "gone_pkg.fetch")
      refute has_element?(view, "[data-testid=plugin-off]")
      refute has_element?(view, "[data-testid=plugin-on]")

      view = used_tab(ctx.site_conn, "gone_pkg")
      assert has_element?(view, "[data-testid=plugin-used-row]", "Old import")
      assert has_element?(view, "[data-testid=plugin-used-row]", "2 steps")

      {:ok, view, _html} = open(ctx.site_conn, Routes.plugin_path("gone_pkg", "settings"))
      assert has_element?(view, "[data-testid=plugin-settings]", "once it is installed")

      {:ok, view, _html} = open(ctx.site_conn, Routes.plugin_path("gone_pkg", "events"))
      refute has_element?(view, "[data-testid=plugin-event]")
    end

    test "a name no workflow and no install knows is not here", ctx do
      {:ok, view, _html} = open(ctx.site_conn, Routes.plugin_path("gone_pkg"))
      refute has_element?(view, "[data-testid=plugin-stats]")
      assert has_element?(view, "[data-testid=plugin-page]", "This plugin is not here")
    end

    test "another site's workflows never make a plugin show here", ctx do
      workflow!("Shop import", ["gone_pkg.fetch"], shop!(ctx))

      {:ok, view, _html} = open(ctx.site_conn, Routes.plugin_path("gone_pkg"))
      refute has_element?(view, "[data-testid=plugin-stats]")
    end
  end

  defp count_rows(html),
    do: html |> String.split(~s(data-testid="plugin-used-row")) |> length() |> Kernel.-(1)

  defmodule AddsLimit do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "automation:settings:limits", initial: %{priority: 50}

    @impl true
    def call(%{rows: rows} = data) do
      row = %{
        name: "test.crawl_hours",
        key: "automation.test.crawl_hours",
        type: :integer,
        label: "Longest crawl",
        unit: "hours",
        min: 1,
        max: 72,
        default: 6
      }

      {:reply, %{data | rows: rows ++ [row]}}
    end
  end

  describe "its own settings" do
    test "the rows it adds to the limits show on its page with their values", ctx do
      :ok = plug_in(SiteLimits.event(), AddsLimit, %{extension: :test})

      {:ok, view, _html} = open(ctx.site_conn, Routes.plugin_path(@package, "settings"))
      assert has_element?(view, "[data-testid=plugin-limit]", "Longest crawl")
      assert has_element?(view, "[data-testid=plugin-limit]", "6 hours")
      assert has_element?(view, "[data-testid=plugin-limits-open]")
    end

    @tag :capture_log
    test "a plugin declares two settings; the page shows them, saves them per site and the plugin reads them",
         ctx do
      :ok = plug_in(PluginSettings.event(), DeclaresSettings, %{extension: :test})
      shop = shop!(ctx)

      assert PluginSettings.read(@package, ctx.site.id) == %{"batch" => 50, "loud" => false}

      {:ok, view, _html} = open(ctx.site_conn, Routes.plugin_path(@package, "settings"))
      assert has_element?(view, "[data-testid=plugin-setting]", "Items in one batch")
      assert has_element?(view, "[data-testid=plugin-setting]", "Tell the owner")
      refute has_element?(view, "[data-testid=plugin-setting]", "broken")

      view |> element("[data-testid=plugin-settings-edit]") |> render_click()

      view
      |> form("#plugin-settings-form-1-form")
      |> render_submit(%{"form" => %{"values" => %{"batch" => "120", "loud" => "true"}}})

      assert render(view) =~ "are saved"
      assert has_element?(view, "[data-testid=plugin-setting]", "120")
      assert PluginSettings.read(@package, ctx.site.id) == %{"batch" => 120, "loud" => true}
      assert PluginSettings.read(@package, shop.shop.id) == %{"batch" => 50, "loud" => false}
    end
  end

  describe "events" do
    test "an event row opens its drawer with the code of a hook on it", ctx do
      {:ok, view, _html} = open(ctx.site_conn, Routes.plugin_path(@package, "events"))

      view |> element("[data-testid=plugin-event]", Events.step_types()) |> render_click()

      assert has_element?(view, "[data-testid=plugin-event-drawer]")

      assert has_element?(
               view,
               "[data-testid=plugin-event-code]",
               ~s(event: "#{Events.step_types()}")
             )

      assert has_element?(view, "[data-testid=plugin-event-hook]", "WorkSteps")
    end

    test "a plugin switched off in another tab updates the open page", ctx do
      {:ok, view, _html} = open(ctx.site_conn, Routes.plugin_path(@package))
      assert has_element?(view, "[data-testid=plugin-off]")

      {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, @package, false, "Not now")

      assert has_element?(view, "[data-testid=plugin-on]")
      refute has_element?(view, "[data-testid=plugin-off]")
    end
  end

  describe "turning it off" do
    @off "[data-testid=plugin-off]"
    @why "[data-testid=plugin-off-why]"
    @field "[data-role=admin-question-reason]"

    test "asks for a reason while workflows use it, and the others read it", ctx do
      workflow!("Nightly sync", ["test.work"], ctx)
      {:ok, view, _html} = open(ctx.site_conn, Routes.plugin_path(@package))

      view |> element(@off) |> render_click()
      assert has_element?(view, "label", "Why (shown to the others)")
      assert has_element?(view, @field)

      render_submit(view, "question_confirm", %{"reason" => " "})
      assert has_element?(view, @field)
      assert Installed.on?(Installed.fetch(@package, ctx.site.id), ctx.site.id)

      render_submit(view, "question_confirm", %{"reason" => " We moved to the new sync "})
      refute Installed.on?(Installed.fetch(@package, ctx.site.id), ctx.site.id)
      who = MishkaAutomation.People.display(ctx.admin)
      said = words("Switched off by #{who}: We moved to the new sync")
      assert has_element?(view, @why, said)

      other =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      {:ok, theirs, _html} =
        build_conn_for_host() |> log_in(other) |> open(Routes.plugin_path(@package))

      assert has_element?(theirs, @why, said)

      view |> element("[data-testid=plugin-on]") |> render_click()
      refute has_element?(view, @why)
      refute has_element?(theirs, @why)
    end

    test "a master on All sites is asked too, and a site reads it as a master's words", ctx do
      on_exit(fn ->
        for key <- [Installed.off_key(), Installed.off_key() <> ".why"],
            do: MishkaCmsCore.Settings.put(key, %{})
      end)

      workflow!("Nightly sync", ["test.work"], ctx)
      {:ok, view, _html} = open(ctx.conn, Routes.plugin_path(@package))
      view |> element(@off) |> render_click()
      render_submit(view, "question_confirm", %{"reason" => "A bad release"})

      {:ok, site, _html} = open(ctx.site_conn, Routes.plugin_path(@package))
      assert has_element?(site, @why, words("Switched off by A master: A bad release"))
    end

    test "with no workflow using it no reason is needed", ctx do
      {:ok, view, _html} = open(ctx.site_conn, Routes.plugin_path(@package))
      view |> element(@off) |> render_click()
      assert has_element?(view, @field)
      render_submit(view, "question_confirm", %{"reason" => ""})
      assert has_element?(view, "[data-testid=plugin-on]")
    end

    test "no caller switches it off without one, and it takes one query to read who did", ctx do
      workflow!("Nightly sync", ["test.work"], ctx)
      off = &Installed.set(ctx.admin, ctx.site.id, @package, false, &1)

      assert {:error, :reason} = off.(nil)
      assert {:error, :reason} = off.("  ")
      assert {:ok, _switches} = off.("Too slow")

      plugin = Installed.fetch(@package, ctx.site.id)
      {why, tables} = queries(fn -> Installed.why(plugin, ctx.site.id, ctx.admin) end)
      assert %{"reason" => "Too slow"} = why
      assert [_] = tables

      assert {:ok, _switches} = Installed.set(ctx.admin, ctx.site.id, @package, true)
      assert {nil, []} = queries(fn -> Installed.why(plugin, ctx.site.id, ctx.admin) end)
    end
  end

  test "a workflow made elsewhere and a hook the installer starts move the open page", ctx do
    view = used_tab(ctx.site_conn, @package)
    master = used_tab(ctx.conn, @package)
    row = "[data-testid=plugin-used-row]"
    refute has_element?(view, row)

    workflow!("Nightly sync", ["test.work"], ctx)

    for open <- [view, master] do
      render(open)
      render_async(open)
      assert has_element?(open, row, "Nightly sync")

      assert open |> element("[data-testid=plugin-used-foot]") |> render() |> unmarked() =~
               "1–1 of 1"
    end

    limit = "[data-testid=plugin-limit]"
    {:ok, view, _html} = open(ctx.site_conn, Routes.plugin_path(@package, "settings"))
    refute has_element?(view, limit)

    :ok = plug_in(SiteLimits.event(), AddsLimit, %{extension: :test})
    render(view)
    assert has_element?(view, limit, "Longest crawl")

    {:ok, _removed} = MishkaInstaller.Event.Event.unregister(:name, AddsLimit, false)
    render(view)
    refute has_element?(view, limit)
  end

  test "Budget is switched off for the site, and for every site by a master on All sites", ctx do
    budget = Installed.budget()
    on_exit(fn -> MishkaCmsCore.Settings.put(Installed.off_key(), %{}) end)

    for {conn, asks, body, off, toast} <- [
          {ctx.site_conn, "Turn off &quot;Budget&quot; for this site?",
           "holds this site&#39;s model calls while it is off",
           "Off: this site's calls are not held by its budgets.",
           "&quot;Budget&quot; is off for this site."},
          {ctx.conn, "Turn off &quot;Budget&quot; for every site?",
           "holds any site&#39;s model calls while it is off",
           "Off: no site's calls are held by its budgets.",
           "&quot;Budget&quot; is off for every site."}
        ] do
      {:ok, view, _html} = open(conn, Routes.plugin_path(budget))
      asked = view |> element("[data-testid=plugin-off]") |> render_click() |> unmarked()
      asked = asked <> unmarked(render(view))
      assert asked =~ asks
      assert asked =~ body

      render_click(view, "question_confirm", %{})
      html = unmarked(render(view))
      assert html =~ toast
      assert has_element?(view, "*", off)
    end
  end

  # The plugin is read after the page connects; its Used by tab is read once it is.
  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    {:ok, view, render_async(view)}
  end

  # A table renamed inside the test's transaction: every read of it fails until it is named back,
  # and the rollback at the end of the test undoes both.
  defp rename!(from, to),
    do: Ecto.Adapters.SQL.query!(MishkaAutomation.Repo, "ALTER TABLE #{from} RENAME TO #{to}")
end
