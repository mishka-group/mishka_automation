# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PersonLinkTest do
  @moduledoc "A person's name is a link only for a reader who may open their page."

  use MishkaAutomation.Test.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomation.People
  alias MishkaAutomationWeb.{PersonLink, Routes}

  # Pages that list people, or stand on the page of the person themselves.
  @own [
    "lib/mishka_automation_web/person_link.ex",
    "lib/mishka_automation_web/live/admin/dashboard/people/index.ex",
    "lib/mishka_automation_web/live/admin/dashboard/people/show.ex",
    "lib/mishka_automation_web/templates/people_rows.ex"
  ]

  setup :automation_site

  setup %{site: site} do
    may = create_user_with_permissions!(["admin:dashboard:automation:project"], site_id: site.id)

    may_not =
      create_user_with_permissions!(["admin:dashboard:automation:agents"], site_id: site.id)

    %{may: may, may_not: may_not, id: Ash.UUIDv7.generate()}
  end

  test "leads to the page, on the tab asked for", %{may: may, id: id} do
    assert PersonLink.path(id, "Lena Fischer", may) == Routes.person_path(id)
    assert PersonLink.path(id, "Lena Fischer", may, "made") == Routes.person_path(id, "made")
  end

  test "is no link for a reader without People, for nobody, nor for a person not named", ctx do
    assert PersonLink.path(ctx.id, "Lena Fischer", ctx.may_not) == nil
    assert PersonLink.path(ctx.id, "Lena Fischer", nil) == nil
    assert PersonLink.path(nil, "Lena Fischer", ctx.may) == nil

    for name <- [nil, "", "someone", People.a_master()],
        do: assert(PersonLink.path(ctx.id, name, ctx.may) == nil)
  end

  test "draws the name either way", ctx do
    drawn =
      &render_component(fn a -> PersonLink.name(a) end, id: ctx.id, name: "Lena", viewer: &1)

    assert drawn.(ctx.may) =~ ~s(href="#{Routes.person_path(ctx.id)}")
    assert drawn.(ctx.may_not) =~ "Lena"
    refute drawn.(ctx.may_not) =~ "href"
  end

  test "is how every page leads to a person" do
    pages = Path.wildcard("lib/mishka_automation_web/**/*.ex") -- @own
    around = for page <- pages, around?(page), do: page

    assert around == [], "ask MishkaAutomationWeb.PersonLink there: #{inspect(around)}"
  end

  defp around?(page), do: File.read!(page) =~ "Routes.person_path("
end
