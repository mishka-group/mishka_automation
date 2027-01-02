# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.SkillCategoriesTest do
  @moduledoc """
  The categories of skills over the hub (#435): an agent reads the list of its person's site, adds
  one only as a person who may write skills, and never reads or uses another site's.
  """
  # The catalogue and the installer's plugins are the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  alias MishkaAutomation.Hub.Call
  alias MishkaAutomation.Skills.Categories

  @list "automation:skill_category:for_site"
  @add "automation:skill_category:create"
  @skill "automation:skill:create"

  setup do
    people = people!(["admin:dashboard:automation:library"])

    reader =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"],
        site_id: people.site.id
      )

    Map.put(people, :reader, reader)
  end

  defp door(user, site), do: caller(user, site.id, read_only: false)

  # As an agent step runs a call its own card approved.
  defp approved(caller, tool, input), do: Call.run(caller, tool, %{"input" => input}, asked: true)

  defp listed(user, site, args \\ %{}) do
    answer = user |> door(site) |> call_tool(@list, args) |> assert_allowed()
    Enum.map(answer["records"], & &1["name"])
  end

  defp folder,
    do: [%{"path" => "SKILL.md", "text" => "---\nname: tone\ndescription: Any.\n---\nBe kind."}]

  test "its person's site's list is read, a master's of the site the call names", ctx do
    MishkaAutomation.add_skill_category!("Marketing", actor: ctx.stranger, tenant: ctx.other.id)
    shipped = ["Writing", "Engineering", "Support"]

    for user <- [ctx.admin, ctx.reader, ctx.master], do: assert(listed(user, ctx.site) == shipped)
    assert listed(ctx.master, ctx.site, on_site(%{}, ctx.other)) == shipped ++ ["Marketing"]
  end

  test "one is added as a person who may write skills, and by nobody else", ctx do
    ctx.reader |> door(ctx.site) |> approved(@add, %{"name" => "Mine"}) |> assert_denied()

    asks = ctx.admin |> door(ctx.site) |> call_tool(@add, %{"input" => %{"name" => "Marketing"}})
    refute match?({:ok, _ran}, asks)
    assert length(Categories.list(ctx.site.id)) == 3

    for {user, name} <- [{ctx.admin, "Marketing"}, {ctx.master, "Legal"}],
        do: user |> door(ctx.site) |> approved(@add, %{"name" => name}) |> assert_allowed()

    assert "Marketing" in listed(ctx.reader, ctx.site)
    assert "Legal" in listed(ctx.reader, ctx.site)
    refute "Legal" in listed(ctx.stranger, ctx.other)
  end

  test "a skill of an unknown category is told the names and how to add one", ctx do
    door = door(ctx.admin, ctx.site)
    refused = approved(door, @skill, %{"category" => "Marketing", "files" => folder()})
    assert_denied(refused)
    assert inspect(refused) =~ "new_category"
    assert inspect(refused) =~ "Writing, Engineering, Support"

    door
    |> approved(@skill, %{"new_category" => "Marketing", "files" => folder()})
    |> assert_allowed()

    assert "Marketing" in listed(ctx.reader, ctx.site)
  end
end
