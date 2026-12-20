# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.ScriptSearchMemoryTest do
  @moduledoc """
  A Lua `knowledge.search` on a site whose live meaning space has 3,072 dimensions, the size of
  Gemini's (#251), runs within a script's memory: the search's work is set aside
  (`MishkaAutomation.Script.uncounted/1`), so its own work (the question's vector, the space's
  centre, the meaning arm's rows) never counts against the script's heap, and the script holds
  only the hits the docs promise. A Test run's search keeps nothing.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge,
    only: [note!: 2, index!: 1, stub_embedder: 2, embed!: 1]

  alias MishkaAutomation.{Knowledge, KnowledgeSearch, Script}

  setup :automation_site

  # 3,071 word lists and the stub's constant: a 3,072-number vector for every text.
  @concepts [["refund", "money back"], ["shipping", "delivery"]] ++
              for(i <- 1..3069, do: ["zq#{i}x"])

  @code ~S"""
  local found = assert(knowledge.search("refund money back", { limit = 3 }))
  return { mode = found.mode, count = #found.hits, title = found.hits[1].title, cite = found.hits[1].cite }
  """

  setup ctx do
    {:ok, memory} = Knowledge.site_memory(ctx.site.id)
    assert %{dimensions: 3072} = stub_embedder(ctx.site, @concepts)

    # More than 20 vectors, so the space has a centre the meaning arm measures against.
    for day <- 1..24 do
      note!(memory,
        title: "Refund policy #{day}",
        text:
          "Refunds take #{day} days. Money back once the order is returned. " <>
            String.duplicate("A long body about how a refund is handled. ", 40),
        actor: ctx.admin
      )
    end

    index!(ctx.site)
    embed!(ctx.site)
    :ok
  end

  test "a script's search on a 3,072-dimension space answers within the default 16 MB", ctx do
    assert {:ok, %{result: %{"mode" => "hybrid", "count" => 3, "title" => "Refund policy" <> _}}} =
             Script.run(@code, site_id: ctx.site.id, actor: ctx.admin)
  end

  test "the search's own work does not count: a cold search runs under a 2 MB script", ctx do
    # A cold search (no question kept on the node) embeds the question and reads the centre; in
    # the script's own process that took more than 3 MB.
    :ets.delete_all_objects(MishkaAutomation.Knowledge.Spaces.Questions)

    assert {:ok, %{result: %{"count" => 3, "cite" => cite}}} =
             Script.run(@code, site_id: ctx.site.id, actor: ctx.admin, memory_mb: 2)

    assert %{"title" => "Refund policy" <> _, "passage" => _, "version" => 1} = cite
    refute Map.has_key?(cite, "piece_id")
  end

  test "a Test run's search keeps nothing it wrote, as the rest of the Test run", ctx do
    before = Ash.count!(KnowledgeSearch, tenant: ctx.site.id, authorize?: false)

    assert {:ok, %{result: %{"count" => 3}}} =
             Script.test_run(@code, site_id: ctx.site.id, actor: ctx.admin)

    assert Ash.count!(KnowledgeSearch, tenant: ctx.site.id, authorize?: false) == before

    assert {:ok, %{result: %{"count" => 3}}} =
             Script.run(@code, site_id: ctx.site.id, actor: ctx.admin)

    assert Ash.count!(KnowledgeSearch, tenant: ctx.site.id, authorize?: false) == before + 1
  end

  test "uncounted work sets the limit aside and puts it back, even when it raises" do
    test = self()
    # 256 KB: a list of 400,000 numbers needs about 6 MB.
    limit = %{size: 32_768, kill: true, error_logger: false, include_shared_binaries: false}

    Task.start(fn ->
      Process.flag(:max_heap_size, limit)
      counted = Script.uncounted(fn -> 1..400_000 |> Enum.to_list() |> length() end)
      kept = Process.info(self(), :max_heap_size)

      raised =
        try do
          Script.uncounted(fn -> raise "down" end)
        rescue
          error -> Exception.message(error)
        end

      send(test, {:uncounted, counted, kept, raised, Process.info(self(), :max_heap_size)})
    end)

    assert_receive {:uncounted, 400_000, {:max_heap_size, %{size: 32_768, kill: true}}, "down",
                    {:max_heap_size, %{size: 32_768, kill: true}}}
  end
end
