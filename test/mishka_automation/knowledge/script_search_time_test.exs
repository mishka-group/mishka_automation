# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.ScriptSearchTimeTest do
  @moduledoc """
  A Lua `knowledge.search` whose question is not kept yet waits for the provider to embed it
  (#252): on a live Gemini space that took more than a second, past the script's default 1 s.
  The wait does not count against the script's time (`MishkaAutomation.Script.uncounted/2`), so
  the script answers, and its log says how long the search waited.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge,
    only: [note!: 2, index!: 1, stub_embedder: 3, embed!: 1]

  alias MishkaAutomation.{Knowledge, Script}

  setup :automation_site

  @code ~S"""
  local found = assert(knowledge.search("refund money back", { limit = 3 }))
  return { count = #found.hits, title = found.hits[1].title }
  """

  setup ctx do
    {:ok, memory} = Knowledge.site_memory(ctx.site.id)

    # Each call to the provider takes 1.5 s, past the script's default 1 s.
    stub_embedder(ctx.site, [["refund", "money back"], ["shipping", "delivery"]], delay_ms: 1500)

    note!(memory,
      title: "Refund policy",
      text: "Refunds take 14 days. Money back once the order is returned.",
      actor: ctx.admin
    )

    index!(ctx.site)
    embed!(ctx.site)
    :ets.delete_all_objects(MishkaAutomation.Knowledge.Spaces.Questions)
    :ok
  end

  test "a cold search that waits 1.5 s on its provider answers within the default 1 s", ctx do
    assert %{ms: 1000} = Script.limits(ctx.site.id, nil, nil)

    assert {:ok, %{result: %{"count" => 1, "title" => "Refund policy"}, log: [waited]}} =
             Script.run(@code, site_id: ctx.site.id, actor: ctx.admin)

    assert waited =~ "knowledge.search waited"
  end
end
