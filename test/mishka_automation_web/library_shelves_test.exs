# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.LibraryShelvesTest do
  @moduledoc """
  The Library's step types page by page (#192): a shelf shows 11 tiles and an "N more" tile, the
  card 4 shelves and "N more categories"; each press shows the next page in place with no query, a
  chip or the words take every shelf back to its first page, and the counts say what matches.
  """
  # serve_localhost!/1 caches the master site for the whole node; the test's shelves are plugins
  # on global events.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Test.Hooks.{LibraryBulkFamilies, LibraryBulkSteps}
  alias MishkaAutomation.Test.Memory
  alias MishkaAutomationWeb.Library.Page
  alias MishkaCmsCore.Accounts.AdminSite

  @path "/admin/dashboard/automation/library"

  setup :serve_localhost!
  setup :automation_site

  setup %{admin: admin} do
    :ok = plug_in(:step_families, LibraryBulkFamilies)
    :ok = plug_in(:step_types, LibraryBulkSteps)
    %{conn: log_in(build_conn_for_host(), admin)}
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    render_async(view)
    view
  end

  defp query(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
  end

  defp tiles(view, shelf),
    do:
      view
      |> query(~s([data-shelf="#{shelf}"] [data-testid=library-step-type]))
      |> LazyHTML.attribute("data-key")

  defp more(view, shelf) do
    view
    |> query(~s([data-shelf="#{shelf}"] [data-testid=library-shelf-more]))
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" ")))
  end

  defp look(tiles),
    do: tiles |> LazyHTML.attribute("class") |> hd() |> String.split()

  defp press_more(view, shelf),
    do:
      view
      |> element(~s([data-shelf="#{shelf}"] [data-testid=library-shelf-more]))
      |> render_click()

  defp shelves(view),
    do: view |> query("[data-testid=library-shelf]") |> LazyHTML.attribute("data-shelf")

  defp items(count), do: for(n <- 1..count, do: %{key: "t#{n}"})

  describe "paged/3" do
    test "a shelf shows 11 tiles and the rest, page by page, all of them once 12 or fewer remain" do
      shelves = [
        %{key: "a", items: items(25)},
        %{key: "b", items: items(12)},
        %{key: "c", items: items(13)}
      ]

      assert %{shelves: [a, b, c], more: 0} = Page.paged(shelves, 1, %{})
      assert {11, 14, 25, nil} == {length(a.items), a.more, a.matched, a.first_new}
      assert {12, 0} == {length(b.items), b.more}
      assert {11, 2} == {length(c.items), c.more}

      assert %{shelves: [a | _rest]} = Page.paged(shelves, 1, %{"a" => 2})
      assert {22, 3, 11} == {length(a.items), a.more, a.first_new}

      assert %{shelves: [a | _rest]} = Page.paged(shelves, 1, %{"a" => 3})
      assert {25, 0} == {length(a.items), a.more}
    end

    test "the card shows 4 shelves and the rest, all of them once 6 or fewer remain" do
      shelves = fn count -> for n <- 1..count, do: %{key: "s#{n}", items: items(1)} end

      assert %{more: 0, shelves: six} = Page.paged(shelves.(6), 1, %{})
      assert length(six) == 6
      assert %{more: 3, shelves: four} = Page.paged(shelves.(7), 1, %{})
      assert [_, _, _, _] = four
      assert %{more: 5, shelves: eight} = Page.paged(shelves.(13), 2, %{})
      assert Enum.map(eight, & &1.first_new) == [nil, nil, nil, nil, 0, nil, nil, nil]
      assert length(eight) == 8
      assert %{more: 0} = Page.paged(shelves.(13), 3, %{})
    end
  end

  describe "the Step types card" do
    test "a shelf of 30 shows 11 and 19 more; each press adds the next 11 in place, with no query",
         ctx do
      view = open(ctx.conn, @path <> "?q=probe.bulk")

      assert ["probe.bulk"] == shelves(view)
      assert length(tiles(view, "probe.bulk")) == 11
      assert ["+ 19 more"] == more(view, "probe.bulk")

      assert has_element?(
               view,
               ~s([data-shelf="probe.bulk"] [data-testid=library-shelf-label]),
               "30 steps"
             )

      {_html, queries} = Memory.queries_anywhere(fn -> press_more(view, "probe.bulk") end)
      assert queries == []

      assert Enum.at(tiles(view, "probe.bulk"), 11) == "probe.bulk_12"
      assert length(tiles(view, "probe.bulk")) == 22

      assert ["probe.bulk_12"] ==
               view
               |> query(
                 ~s([data-shelf="probe.bulk"] [data-testid=library-step-type][phx-mounted])
               )
               |> LazyHTML.attribute("data-key")

      assert ["+ 8 more"] == more(view, "probe.bulk")

      press_more(view, "probe.bulk")
      assert length(tiles(view, "probe.bulk")) == 30
      assert [] == more(view, "probe.bulk")
    end

    test "a step type's whole key is in its tile, on two lines at most, and shows on hover",
         ctx do
      view = open(ctx.conn, @path <> "?q=probe.bulk")
      tile = query(view, ~s([data-testid=library-step-type][data-key="probe.bulk_01"]))

      assert LazyHTML.text(tile) =~ "probe.bulk_01"
      assert [title] = LazyHTML.attribute(tile, "title")
      assert String.starts_with?(title, "probe.bulk_01\n")
      assert LazyHTML.to_html(tile) =~ "line-clamp-2"
    end

    test "the N more tile is a step tile to look at, and a button to press with the keyboard",
         ctx do
      view = open(ctx.conn, @path <> "?q=probe.bulk")
      look = fn testid -> view |> query("[data-testid=#{testid}]") |> look() end

      assert Enum.sort(look.("library-shelf-more") -- ~w(cursor-pointer text-left)) ==
               Enum.sort(look.("library-step-type") -- ~w(no-underline))

      assert has_element?(view, "button[type=button][data-testid=library-shelf-more]")
    end

    test "a master, on All sites and on one site, pages as a site admin does", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      conn = log_in(build_conn_for_host(), master)

      pages =
        for {conn, site_id} <- [{ctx.conn, nil}, {conn, AdminSite.all()}, {conn, ctx.site.id}] do
          if site_id, do: :ok = AdminSite.keep(master, site_id)
          view = open(conn, @path <> "?q=probe.bulk")
          first = {tiles(view, "probe.bulk"), more(view, "probe.bulk")}
          press_more(view, "probe.bulk")
          {first, tiles(view, "probe.bulk"), more(view, "probe.bulk")}
        end

      assert [{{first, ["+ 19 more"]}, second, ["+ 8 more"]}] = Enum.uniq(pages)
      assert {length(first), length(second)} == {11, 22}
    end

    test "a shelf of 12 shows all 12, a shelf of 13 shows 11 and 2 more", ctx do
      view = open(ctx.conn, @path <> "?q=probe.dozen")
      assert length(tiles(view, "probe.dozen")) == 12
      assert [] == more(view, "probe.dozen")

      view = open(ctx.conn, @path <> "?q=probe.thirteen")
      assert length(tiles(view, "probe.thirteen")) == 11
      assert ["+ 2 more"] == more(view, "probe.thirteen")
    end

    test "4 shelves, then N more categories, each press the next 4; a chip goes back to the first page",
         ctx do
      view = open(ctx.conn, @path)
      all = length(Page.step_types(ctx.site.id).shelves)

      assert length(shelves(view)) == 4

      assert has_element?(
               view,
               "[data-testid=library-shelves-more]",
               "#{all - 4} more categories"
             )

      {_html, queries} =
        Memory.queries_anywhere(fn ->
          view |> element("[data-testid=library-shelves-more]") |> render_click()
        end)

      assert queries == []
      assert length(shelves(view)) == min(8, all)

      view |> element("[data-testid=library-risk-flow]") |> render_click()
      assert length(shelves(view)) <= 4

      assert [] ==
               view |> query("[data-testid=library-shelf-tiles] [phx-mounted]") |> Enum.to_list()
    end

    test "new words go back to the first page of every shelf", ctx do
      view = open(ctx.conn, @path <> "?q=probe.bulk")
      press_more(view, "probe.bulk")
      assert length(tiles(view, "probe.bulk")) == 22

      render_patch(view, @path <> "?q=bulk")
      assert length(tiles(view, "probe.bulk")) == 11
      assert ["+ 19 more"] == more(view, "probe.bulk")
    end
  end
end
