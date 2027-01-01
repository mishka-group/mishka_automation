# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.MasterBandTest do
  @moduledoc """
  What a master sees of the sites over every Automation page (#75): the "Master view" band while
  they look at All sites, with a button for a site and its workflows, and the same numbers on the
  rows of the site switcher. A site's own people and a master in one site see no band.
  """
  # serve_localhost!/1 caches the master site for the node; the hooks are on global events.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Hooks.{TopbarBands, TopbarSites}
  alias MishkaAutomation.Resources.Notifiers.CountWorkflows
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Sidebar.Counts
  alias MishkaCmsCore.Test.Installer

  @band "[data-testid=master-band]"
  @text "[data-testid=master-band-text]"

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    Installer.register!(TopbarBands, MishkaCmsCore.Layouts.TopbarBands.event())
    Installer.register!(TopbarSites, MishkaCmsCore.Layouts.SiteSwitcher.event())

    second = site!("Second site")
    Counts.put(CountWorkflows.key(), 1040, :plain, ctx.site.id)
    Counts.put(CountWorkflows.key(), 318, :plain, second.id)

    on_exit(fn ->
      for id <- [ctx.site.id, second.id], do: Counts.put(CountWorkflows.key(), 0, :plain, id)
    end)

    {:ok, second: second, master: create_user_with_permissions!(["*"])}
  end

  defp site!(name) do
    site = create_site!(name: name, active: true)
    cache_site(site)
    on_exit(fn -> SiteState.delete(site.id) end)
    site
  end

  defp open(person, path \\ Routes.workflows_path()) do
    {:ok, view, _html} = build_conn_for_host() |> log_in(person) |> live(path)
    render_async(view)
    view
  end

  defp site(id), do: "[data-testid=master-band-site][data-site='#{id}']"
  defp row(id), do: "[data-testid=site-switcher-site-#{id}-count]"
  defp all, do: elem(Counts.for_viewer(nil)[CountWorkflows.key()], 0)
  defp words(view, selector), do: view |> element(selector) |> render() |> unmarked()

  test "a master on All sites sees every site's workflows, and their sum", ctx do
    view = open(ctx.master)

    assert words(view, @text) =~
             "All 2 sites: #{Localized.number(all())} workflows. " <>
               "Every row names its site, and what you change on it is changed there."

    assert words(view, site(ctx.site.id)) =~ "1,040"
    assert words(view, site(ctx.second.id)) =~ "318"
    refute has_element?(view, "[data-testid=master-band-more]")

    assert words(view, row(ctx.second.id)) =~ "318"
    assert words(view, "[data-testid=site-switcher-all-count]") =~ "#{all()}"
  end

  test "the numbers of the band and of the switcher move on an open page", ctx do
    view = open(ctx.master)
    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Counts.topic())
    {key, second} = {CountWorkflows.key(), ctx.second.id}

    :ok = Counts.put(key, 319, :plain, second)
    assert_receive {:sidebar_count, ^key, 319, :plain, ^second}

    assert words(view, site(second)) =~ "319"
    assert words(view, row(second)) =~ "319"
    assert words(view, "[data-testid=site-switcher-all-count]") =~ "#{all()}"
  end

  test "a site's button opens that site alone, on the page the master is on", ctx do
    view = open(ctx.master)
    view |> element(site(ctx.second.id)) |> render_click()

    {to, _flash} = assert_redirect(view)
    assert URI.parse(to).path == Routes.workflows_path()
    assert AdminSite.chosen(ctx.master) == ctx.second.id
    refute has_element?(open(ctx.master), @band)
  end

  test "with more sites than the band has room for, the last button opens the switcher", ctx do
    for name <- ["Third site", "Fourth site"], do: site!(name)
    view = open(ctx.master)

    assert view
           |> render()
           |> LazyHTML.from_fragment()
           |> LazyHTML.query(@band <> " [data-site]")
           |> Enum.count() == 3

    assert words(view, "[data-testid=master-band-more]") =~ "1 more"

    assert has_element?(
             view,
             "[data-testid=master-band-more][phx-click*='#admin-site-switcher-panel']"
           )

    assert has_element?(view, "#admin-site-switcher-panel")
  end

  test "a site's admin, a master in one site and a CMS with one site have no band", ctx do
    refute has_element?(open(ctx.admin), @band)

    :ok = AdminSite.keep(ctx.master, ctx.site.id)
    refute has_element?(open(ctx.master), @band)

    :ok = AdminSite.keep(ctx.master, AdminSite.all())
    SiteState.delete(ctx.second.id)
    refute has_element?(open(ctx.master), @band)
  end

  test "a master who may not open Workflows sees the band and the switcher without numbers",
       ctx do
    reader = create_user_with_permissions!(["admin:dashboard:automation:library"])
    view = open(reader, Routes.library_path())

    assert words(view, @text) =~ "All 2 sites. Every row names its site"
    refute words(view, site(ctx.second.id)) =~ "318"
    refute has_element?(view, row(ctx.second.id))
  end

  test "another page of the admin gets neither the band nor the numbers", ctx do
    data = %{
      current_user: ctx.master,
      current_path: "/admin/dashboard/automations",
      bands: [],
      sites: [%{id: ctx.site.id, name: "One", count: nil}],
      all: %{count: nil}
    }

    assert TopbarBands.call(data) == {:reply, data}
    assert TopbarSites.call(data) == {:reply, data}
  end
end
