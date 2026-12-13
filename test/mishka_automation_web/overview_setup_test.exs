# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.OverviewSetupTest do
  @moduledoc """
  Setting Automation up again from the Overview (the core's `ExtensionInstallerPanel`): a site
  marked installed before the Agent access page shipped has none, and the Doctor's Repair, pressed
  by a master (who picks the site) or the site's own admin, writes the page, its component and the
  header's signed-in-only link, and a second press writes nothing more. A site not set up shows
  the "Not set up" badge, and the hub page's Agent access card sets it up or opens it.
  """
  use MishkaAutomation.Test.HubPageCase

  require Ash.Query

  alias MishkaAutomation.Provision
  alias MishkaCmsCore.Install.{Extensions, StarterContent}
  alias MishkaCmsCore.Runtime.{Component, Layout, Page, Stylesheet}

  @runtime ~w(admin:dashboard:runtime:site admin:dashboard:runtime:component admin:dashboard:runtime:page admin:dashboard:setting)

  setup do
    dir = Path.join(System.tmp_dir!(), "automation_setup_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    Application.put_env(:mishka_cms_core, :media_static_dir, dir)

    on_exit(fn ->
      Application.delete_env(:mishka_cms_core, :media_static_dir)
      File.rm_rf(dir)
    end)
  end

  defp pages(site) do
    Page
    |> Ash.Query.filter(path == ^Provision.page_path())
    |> Ash.read!(authorize?: false, tenant: site.id)
  end

  defp components(site) do
    Component
    |> Ash.Query.filter(name == "automation-agent-access")
    |> Ash.read!(authorize?: false, tenant: site.id)
  end

  defp header(site) do
    Layout
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> Ash.Query.filter(site_id == ^site.id and name == "site-main")
    |> Ash.read_one!(authorize?: false)
    |> Map.fetch!(:template)
  end

  defp count(text, part), do: length(String.split(text, part)) - 1

  # The starter's theme is a stylesheet, and saving one runs the Tailwind binary
  # (`StylesheetCompiles`), which a machine without it downloads first: the test hung on that
  # download. The theme is put in place as data, so the starter content finds it held and writes
  # the layout, the header and the rest, which is what these tests read.
  defp theme_in_place!(site) do
    Ash.Seed.seed!(Stylesheet, %{
      name: "site-theme",
      content: StarterContent.theme_css(),
      kind: :theme,
      format: :css,
      priority: 10,
      active: true,
      site_id: site.id
    })
  end

  defp repair(view, site) do
    view
    |> form("#automation-provision-form", %{"site_id" => site.id})
    |> render_submit()
  end

  defp runtime_admin(ctx) do
    admin =
      create_user_with_permissions!(@runtime ++ ["admin:dashboard:automation:hub"],
        site_id: ctx.site.id
      )

    log_in(build_conn_for_host(), admin)
  end

  describe "the Doctor's Repair on a site installed before the page shipped" do
    test "a master and the site's admin put the page, its block and the header link back, once",
         ctx do
      theme_in_place!(ctx.site)
      StarterContent.seed!(ctx.site)
      assert pages(ctx.site) == [] and components(ctx.site) == []

      for conn <- [ctx.master_conn, runtime_admin(ctx)] do
        {:ok, view, _html} = live(conn, "/admin/dashboard/automation")

        assert has_element?(view, "#automation-kit-upgrade-open")
        refute has_element?(view, "#automation-provision-badge")

        repair(view, ctx.site)

        assert [%{extra: %{"signed_in_only" => true}}] = pages(ctx.site)
        assert [_component] = components(ctx.site)
        assert count(header(ctx.site), ~s|navigate="/account/agent-access"|) == 1
        assert header(ctx.site) =~ ~s|:if={assigns[:current_user]}|
      end

      assert %{pages: [], components: []} = Provision.install(ctx.site.id, ctx.master)
      assert [_one] = pages(ctx.site)
      assert count(header(ctx.site), ~s|navigate="/account/agent-access"|) == 1

      {:ok, view, _html} = MishkaAutomation.Test.AgentAccessPage.open(nil, ctx.site)
      assert has_element?(view, "[data-agent-access=signed-out]")
      assert [_still_one] = pages(ctx.site)
    end

    test "someone who may not write the site's pages is offered neither the Doctor nor Repair",
         ctx do
      {:ok, view, _html} = live(ctx.site_admin_conn, "/admin/dashboard/automation")

      refute has_element?(view, "#automation-kit-upgrade-open")
      refute has_element?(view, "#automation-provision-form")
    end

    test "a site not set up shows the badge, which opens the installer", ctx do
      other = create_site!()
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(ctx.master, other.id)
      refute Extensions.installed?(other.id, :mishka_automation)

      {:ok, view, _html} = live(ctx.master_conn, "/admin/dashboard/automation")
      assert has_element?(view, "[data-testid=automation-home]")

      view |> element("#automation-provision-badge") |> render_click()
      assert has_element?(view, "#automation-provision-first-run")
    end
  end

  describe "on a phone, where the head is hidden" do
    defp ids(html) do
      html |> LazyHTML.from_document() |> LazyHTML.query("[id]") |> LazyHTML.attribute("id")
    end

    test "the Doctor sits in a row of its own and opens the same checks, with no id twice", ctx do
      {:ok, view, html} = live(ctx.master_conn, "/admin/dashboard/automation")
      row = "[data-testid=automation-home] > [data-testid=home-phone-actions]"

      assert has_element?(view, "#{row} #automation-kit-upgrade-phone-open")
      assert has_element?(view, "#automation-kit-upgrade-open")
      assert has_element?(view, "#automation-kit-upgrade-checks[data-state=idle]")

      view |> element("#automation-kit-upgrade-phone-open") |> render_click()
      refute has_element?(view, "#automation-kit-upgrade-checks[data-state=idle]")

      all = ids(html)
      assert all -- Enum.uniq(all) == []
    end

    test "the Not set up badge sits in the row and opens the installer", ctx do
      other = create_site!()
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(ctx.master, other.id)

      {:ok, view, _html} = live(ctx.master_conn, "/admin/dashboard/automation")
      row = "[data-testid=automation-home] > [data-testid=home-phone-actions]"

      assert has_element?(view, "#{row} #automation-provision-phone-badge")
      refute has_element?(view, "#{row} #automation-kit-upgrade-phone-open")

      view |> element("#automation-provision-phone-badge") |> render_click()
      assert has_element?(view, "#automation-provision-first-run")
    end

    test "someone who may not set Automation up gets no phone row", ctx do
      {:ok, view, _html} = live(ctx.site_admin_conn, "/admin/dashboard/automation")
      refute has_element?(view, "[data-testid=home-phone-actions]")
    end
  end

  describe "the hub page's Agent access card" do
    test "says Set it up on a site with no page, sets it up, then opens it", ctx do
      {:ok, view, _html} = open_hub(ctx.master_conn)

      assert has_element?(view, "[data-testid=hub-agent-access][data-state=missing]")
      view |> element("[data-testid=hub-agent-access-set-up]") |> render_click()

      assert [_page] = pages(ctx.site)
      assert has_element?(view, "[data-testid=hub-agent-access][data-state=ready]")

      assert has_element?(
               view,
               ~s([data-testid=hub-agent-access-open][href="/account/agent-access"])
             )
    end

    test "a reader who may not write pages is told who can, and the head opens their own page",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      assert has_element?(view, "[data-testid=hub-agent-access][data-state=missing]")
      refute has_element?(view, "[data-testid=hub-agent-access-set-up]")
      assert has_element?(view, "[data-testid=hub-agent-access-not-allowed]")

      Provision.install(ctx.site.id, ctx.master)
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      view |> element("[data-testid=hub-head-automation\\.hub\\.own_access]") |> render_click()
      assert_redirect(view, "/account/agent-access")
    end
  end
end
