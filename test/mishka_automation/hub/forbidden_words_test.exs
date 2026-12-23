# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ForbiddenWordsTest do
  @moduledoc """
  A call a policy refuses says in one sentence what is missing and what to do, so an agent stops
  and tells a person: the policy's own words, or the permissions one of which its person lacks. A
  record of another site reads exactly as one that does not exist.
  """
  # The test's tools are plugins on global events.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Hub.{Error, Reach}
  alias MishkaAutomation.Workflow

  @moduletag :capture_log

  setup do
    people = people!(["admin:dashboard:*"])
    draft = trigger_draft(%{"type" => "manual"})

    [mine, theirs] =
      for {site, user} <- [{people.site, people.admin}, {people.other, people.stranger}] do
        opts = [actor: user, tenant: site.id]
        project = create_project!([name: "Shop"] ++ opts)
        create_workflow!([name: "Digest", project_id: project.id, draft: draft] ++ opts)
      end

    hubs =
      for who <- [people.admin, people.master],
          do: caller(who, people.site.id, group: "all", read_only: false)

    Map.merge(people, %{mine: mine, theirs: theirs, hubs: hubs})
  end

  defp said!(hub, tool, args) do
    assert {outcome, _why} = answer = call_tool(hub, tool, args)
    assert outcome in [:failed, :refused], inspect(answer)
    table = Error.of(answer)
    {table["class"], table |> Error.sentence_of() |> unmarked()}
  end

  test "agents off for a workflow say so, and another site's workflow is only not there", ctx do
    [admin, _master] = ctx.hubs

    assert {"forbidden", said} =
             said!(admin, "workflows.read_graph", %{"input" => %{"id" => ctx.mine.id}})

    assert said =~ "Agents are off" and said =~ "Assistant tab"

    none = said!(admin, "workflows.read_graph", %{"input" => %{"id" => Ash.UUID.generate()}})
    assert none == said!(admin, "workflows.read_graph", %{"input" => %{"id" => ctx.theirs.id}})
    assert {"not_found", _} = none
  end

  test "agents off for a page say so", ctx do
    page = create_page!(site_id: ctx.site.id, name: "Home", template: "<p>Hello</p>")

    for hub <- ctx.hubs do
      args = %{"input" => %{"source" => "page", "id" => page.id}}
      assert {"forbidden", said} = said!(hub, "builder:document:read", args)
      assert said =~ "Agents are off for this page"
    end
  end

  test "a missing permission is named" do
    user =
      create_user_with_permissions!(["admin:dashboard:blog:post"], site_id: create_site!().id)

    names = Workflow |> Reach.plan(:create) |> Reach.missing(user)
    assert names != [] and Enum.all?(names, &String.starts_with?(&1, "admin:dashboard"))

    master = create_user_with_permissions!(["*"])
    assert Workflow |> Reach.plan(:create) |> Reach.missing(master) == []
  end

  test "a name nobody has tells the agent not to guess", ctx do
    [admin | _] = ctx.hubs
    assert {"not_found", said} = said!(admin, "blog:blog_post:drafts", %{})
    assert said =~ "Don't guess names" and said =~ "find_tools"
  end
end
