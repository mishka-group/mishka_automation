# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ControlSitePickTest do
  @moduledoc """
  The Control room's two site picks for a master, the live map's (`MishkaAutomationWeb.Control.SitePick`)
  and the log's (`site`, a gervaz relation filter in the page's `FilterBar`): each is a combobox
  that searches the sites as it is typed and pages them past one page with "Load more", since a
  master may hold many sites; the map's keeps the pick as the master's site, the log's sets
  `?site=`, and "All sites" (the log's cleared box) reads every site. A site admin has neither and
  cannot set the log's.
  """
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomationWeb.Control.SitePick
  alias MishkaAutomationWeb.NextGervaz
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Runtime.States.SiteState

  @path "/admin/dashboard/automation/control"

  setup :serve_localhost!
  setup :automation_site

  setup do
    sites = for n <- 1..16, do: create_site!(name: "Pick #{String.pad_leading("#{n}", 2, "0")}")
    master = create_user_with_permissions!(["admin:dashboard:*"])
    %{sites: sites, master: master}
  end

  defp open(user, path \\ @path) do
    {:ok, view, _html} = live(log_in(build_conn_for_host(), user), path)
    render_async(view)
    view
  end

  defp shown(view, list) do
    view
    |> element(list)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(~s([role="option"]))
    |> Enum.map(&LazyHTML.text/1)
    |> Enum.map(&String.trim/1)
  end

  defp active, do: length(SiteState.get_active_sites())

  describe "the live map's site pick" do
    @list "#search-select-control-pick-site-site-list"

    test "searches the sites, pages them, and keeps the pick as the master's site", ctx do
      view = open(ctx.master)
      pick = with_target(view, "#control-pick-site")

      assert has_element?(view, ~s([data-testid=control-pick-site] input[role="combobox"]))
      refute has_element?(view, ~s([data-testid=control-pick-site] select))

      assert "All #{active()} sites" in attribute_words(
               view,
               ~s([data-testid=control-pick-site] input[name="_search_site"]),
               "value"
             )

      render_click(pick, "relation_focus", %{"filter" => "site"})
      first = shown(view, @list)
      assert unmarked(hd(first)) == "All #{active()} sites"
      assert length(first) == SitePick.per_page() + 1
      assert unmarked(render(view)) =~ "Load more"

      render_click(pick, "relation_load_more", %{"filter" => "site"})
      assert length(shown(view, @list)) == active() + 1
      refute unmarked(view |> element("#control-pick-site") |> render()) =~ "Load more"

      render_keyup(pick, "relation_search", %{"filter" => "site", "value" => "pick-07"})
      assert shown(view, @list) == ["pick-07"]

      render_keyup(pick, "relation_search", %{"filter" => "site", "value" => "nothing like it"})
      assert shown(view, @list) == []
      assert unmarked(view |> element("#control-pick-site") |> render()) =~ "No site matches"

      site = Enum.find(ctx.sites, &(unmarked(&1.name) == "pick-07"))

      assert {:error, {:live_redirect, %{to: @path}}} =
               render_click(pick, "relation_select", %{
                 "filter" => "site",
                 "id" => site.id,
                 "label" => "pick-07"
               })

      assert AdminSite.chosen(ctx.master) == site.id

      view = open(ctx.master)

      assert has_element?(
               view,
               ~s([data-testid=control-pick-site] input[name="_search_site"][value="pick-07"])
             )

      refute has_element?(view, "[data-testid=control-event-site]")

      assert {:error, {:live_redirect, %{to: @path}}} =
               view
               |> with_target("#control-pick-site")
               |> render_click("relation_select", %{"filter" => "site", "id" => AdminSite.all()})

      assert AdminSite.chosen(ctx.master) == AdminSite.all()
    end

    test "a pick of a site that is not there changes nothing", ctx do
      view = open(ctx.master)

      view
      |> with_target("#control-pick-site")
      |> render_click("relation_select", %{"filter" => "site", "id" => Ecto.UUID.generate()})

      assert AdminSite.chosen(ctx.master) == AdminSite.all()
    end
  end

  describe "the log's site filter" do
    @list "#search-select-control-log-filters-site-list"

    test "searches the sites, pages them past 15, and sets ?site=; cleared it reads every site",
         ctx do
      view = open(ctx.master, @path <> "?level=debug")
      bar = with_target(view, "#control-log-filters")

      assert has_element?(view, ~s([data-testid=control-event-site] input[role="combobox"]))
      refute has_element?(view, ~s([data-testid=control-event-site] select))

      assert "All #{active()} sites" in attribute_words(
               view,
               ~s([data-testid=control-event-site] input),
               "placeholder"
             )

      render_click(bar, "relation_focus", %{"filter" => "site"})
      assert length(shown(view, @list)) == 15

      assert unmarked(view |> element("[data-testid=control-event-site]") |> render()) =~
               "Load more"

      render_click(bar, "relation_load_more", %{"filter" => "site"})
      assert length(shown(view, @list)) == active()

      render_keyup(bar, "relation_search", %{"filter" => "site", "value" => "pick-1"})
      assert Enum.sort(shown(view, @list)) == Enum.map(10..16, &"pick-#{&1}")

      site = Enum.find(ctx.sites, &(unmarked(&1.name) == "pick-12"))

      render_click(bar, "relation_select", %{
        "filter" => "site",
        "id" => site.id,
        "label" => "pick-12"
      })

      assert_patch(view, @path <> "?level=debug&site=#{site.id}")

      assert has_element?(
               view,
               ~s([data-testid=control-event-site] input[name="_search_site"][value="pick-12"])
             )

      render_click(bar, "relation_clear", %{"filter" => "site"})
      assert_patch(view, @path <> "?level=debug")
    end

    if NextGervaz.keeps_late_picks?() do
      test "a site picked just before a word is typed in the search stays", ctx do
        [first, other | _more] = ctx.sites
        view = open(ctx.master, @path <> "?level=debug&site=#{first.id}")
        bar = with_target(view, "#control-log-filters")
        assert has_element?(view, ~s(#control-filters input[name="site"][value="#{first.id}"]))
        assert has_element?(view, ~s(#control-filters input[name="_gervaz_picks"][value="0"]))

        render_click(bar, "relation_select", %{
          "filter" => "site",
          "id" => other.id,
          "label" => other.name
        })

        assert_patch(view, @path <> "?level=debug&site=#{other.id}")

        render_change(bar, "filter", %{
          "_gervaz_picks" => "0",
          "_target" => ["q"],
          "site" => first.id,
          "q" => "disk"
        })

        assert_patch(view, @path <> "?level=debug&q=disk&site=#{other.id}")
      end
    end

    test "a site given in the address is drawn with its name", ctx do
      site = Enum.find(ctx.sites, &(&1.name == "pick-03"))
      view = open(ctx.master, @path <> "?level=debug&site=#{site.id}")

      assert has_element?(
               view,
               ~s([data-testid=control-event-site] input[name="_search_site"][value="pick-03"])
             )
    end
  end

  test "a site admin has no site pick and cannot set the log's", ctx do
    view = open(ctx.admin, @path <> "?level=debug")

    refute has_element?(view, "[data-testid=control-pick-site]")
    refute has_element?(view, "[data-testid=control-event-site]")

    other = hd(ctx.sites)

    view
    |> with_target("#control-log-filters")
    |> render_click("relation_select", %{"filter" => "site", "id" => other.id})

    refute_patched(view)
  end
end
