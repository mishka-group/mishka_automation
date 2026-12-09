# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PluginPageTest do
  @moduledoc """
  One plugin's page (#74): its Used by tab lists only the workflows that hold what the plugin adds,
  each with how many of its steps are the plugin's, one site's for a site admin and every site's,
  named with their site, for a master on All sites, searched by name and a page at a time; its
  event words come from `MishkaAutomation.Events`; a plugin the workflows still name but that is
  no longer installed shows as not installed.
  """
  # `plug_in/3` rebuilds a global event, and serve_localhost!/1 caches the master site for the
  # whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{Events, Plugins}
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.Test.Factory
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Plugin
  alias MishkaAutomationWeb.Routes

  @package "test"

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
    {:ok, view, _html} = live(conn, path)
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
      assert has_element?(view, "[data-testid=plugin-used-foot]", "1–20 of 22")

      view |> element("[data-testid=plugin-used-next]") |> render_click()
      render_async(view)
      assert render(view) |> count_rows() == 2

      view = used_tab(ctx.site_conn, @package, %{"q" => "nightly"})
      assert render(view) |> count_rows() == 1
      assert has_element?(view, "[data-testid=plugin-used-row]", "Nightly report")
    end

    test "its page is read in two queries, whatever the number of workflows", ctx do
      for at <- 1..3, do: workflow!("Sync #{at}", ["test.work"], ctx)
      plugin = Installed.fetch(@package, ctx.site.id)

      {{:ok, %{workflows: workflows, count: 3}}, tables} =
        queries(fn -> Installed.used_by(plugin, ctx.site.id) end)

      assert length(workflows) == 3
      assert Enum.all?(workflows, &(&1.plugin_step_count == 1))
      assert length(tables) == 2

      {{:ok, %{count: 3}}, tables} = queries(fn -> Installed.used_by(plugin, nil) end)
      assert length(tables) == 2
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

      for event <- Enum.uniq(events ++ kind_events) do
        refute Plugin.event_text(event) == Plugin.event_text("no:such:event"), event
      end
    end

    test "a plugin on the step types event says it adds step types", ctx do
      {:ok, view, _html} = live(ctx.site_conn, Routes.plugin_path(@package, "events"))
      assert has_element?(view, "[data-testid=plugin-event]", Events.step_types())
      assert has_element?(view, "[data-testid=plugin-event]", "adds step types")
    end
  end

  describe "not installed" do
    test "a plugin the workflows still name shows as not installed, with what uses it", ctx do
      workflow!("Old import", ["gone_pkg.fetch", "gone_pkg.fetch"], ctx)

      {:ok, view, _html} = live(ctx.site_conn, Routes.plugin_path("gone_pkg"))
      assert has_element?(view, "[data-testid=plugin-state]", "Not installed")
      assert has_element?(view, "[data-testid=plugin-missing]")
      assert has_element?(view, "[data-testid=plugin-adds]", "gone_pkg.fetch")
      refute has_element?(view, "[data-testid=plugin-off]")
      refute has_element?(view, "[data-testid=plugin-on]")

      view = used_tab(ctx.site_conn, "gone_pkg")
      assert has_element?(view, "[data-testid=plugin-used-row]", "Old import")
      assert has_element?(view, "[data-testid=plugin-used-row]", "2 steps")

      {:ok, view, _html} = live(ctx.site_conn, Routes.plugin_path("gone_pkg", "settings"))
      assert has_element?(view, "[data-testid=plugin-settings]", "once it is installed")

      {:ok, view, _html} = live(ctx.site_conn, Routes.plugin_path("gone_pkg", "events"))
      refute has_element?(view, "[data-testid=plugin-event]")
    end

    test "a name no workflow and no install knows is not here", ctx do
      {:ok, view, _html} = live(ctx.site_conn, Routes.plugin_path("gone_pkg"))
      refute has_element?(view, "[data-testid=plugin-stats]")
      assert has_element?(view, "[data-testid=plugin-page]", "This plugin is not here")
    end

    test "another site's workflows never make a plugin show here", ctx do
      workflow!("Shop import", ["gone_pkg.fetch"], shop!(ctx))

      {:ok, view, _html} = live(ctx.site_conn, Routes.plugin_path("gone_pkg"))
      refute has_element?(view, "[data-testid=plugin-stats]")
    end
  end

  defp count_rows(html),
    do: html |> String.split(~s(data-testid="plugin-used-row")) |> length() |> Kernel.-(1)
end
