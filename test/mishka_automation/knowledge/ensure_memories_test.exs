# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.EnsureMemoriesTest do
  @moduledoc """
  A site set up, or a project made, before Knowledge (#230) gets its Site memory and its projects'
  memories (#233): `Knowledge.ensure_memories/1`, run by Automation's install and by the seed's
  "knowledge" part. A second run makes nothing.
  """

  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.{Knowledge, KnowledgeMemory}

  setup :automation_site

  defp memories(site_id) do
    KnowledgeMemory
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.map(&{&1.origin, &1.project_id})
    |> Enum.sort()
  end

  test "a project with no memory gets one, and the site its Site memory; a second run makes none",
       ctx do
    forget_memories(ctx.site.id)

    assert memories(ctx.site.id) == []

    assert {:ok, 1} = Knowledge.ensure_memories(ctx.site.id)
    assert memories(ctx.site.id) == [{:project, ctx.project.id}, {:site, nil}]

    assert {:ok, 0} = Knowledge.ensure_memories(ctx.site.id)
    assert length(memories(ctx.site.id)) == 2
  end

  test "the seed's knowledge part makes the missing memories, in production too", ctx do
    forget_memories(ctx.site.id)
    payload = %{key: "mishka_automation", part: "knowledge", site_id: ctx.site.id, reports: []}

    assert {:reply, %{reports: [%{memories: 1}]}} = MishkaAutomation.Hooks.Seed.call(payload)
    assert memories(ctx.site.id) == [{:project, ctx.project.id}, {:site, nil}]
  end

  # A site from before #230 has no memory row: no action deletes a site's or a project's own
  # memory, so the test removes them as the table stood then.
  defp forget_memories(site_id) do
    Ecto.Adapters.SQL.query!(
      MishkaAutomation.Repo,
      "DELETE FROM mishka_automation_knowledge_memories WHERE site_id = $1",
      [Ecto.UUID.dump!(site_id)]
    )
  end
end
