# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.ScaleTest do
  @moduledoc """
  Knowledge at the size of a large install (#245): 500 sites and a million pieces with their
  vectors (`MishkaAutomation.Test.KnowledgeScale`, written in set-based SQL in this test's own
  transaction, so nothing stays), one site of 200,000 pieces, a quarter of the sites with 100.
  It holds what `docs/knowledge.md` ("Scale") says:

    * each search reads one partition of the pieces and of the vectors, and never a whole
      partition (no sequential scan of either);
    * the words arm of the large site reads the GIN index (a site of a few thousand pieces may
      read its memories' index, as cheap there); the meaning arm of the large site reads its HNSW index,
      and a small site's few vectors are sorted exactly (no HNSW scan);
    * the queries of a search (five by words, seven with meaning, however many pieces match,
      past the transaction of search's settings, `MishkaAutomation.Knowledge.Retriever.planned/2`);
    * the 95th percentile of 40 searches by words and in hybrid mode, as an Automation admin and
      as a member of one project (the permission filter), under the budgets below.

  Excluded by default and about 20 minutes on a laptop, with 5 GB of disk while it runs (the
  writes and the HNSW build are most of it); run it alone, on a database of its own:

      MIX_TEST_PARTITION=_scale mix test test/mishka_automation/knowledge/scale_test.exs --include scale

  `KNOWLEDGE_SCALE_SITES`, `KNOWLEDGE_SCALE_PIECES` and `KNOWLEDGE_SCALE_LARGE` change the sizes.
  It prints p50 and p95 of each search with its queries and plans.
  """
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias MishkaAutomation.Knowledge.{Reader, Spaces}
  alias MishkaAutomation.Knowledge.Retriever.Meaning
  alias MishkaAutomation.Test.KnowledgeScale

  @moduletag :scale
  @moduletag timeout: :infinity
  @sites "KNOWLEDGE_SCALE_SITES" |> System.get_env("500") |> String.to_integer()
  @pieces "KNOWLEDGE_SCALE_PIECES" |> System.get_env("1000000") |> String.to_integer()
  @large "KNOWLEDGE_SCALE_LARGE" |> System.get_env("200000") |> String.to_integer()
  @times 40

  setup do
    pid =
      Sandbox.start_owner!(MishkaAutomation.Repo, shared: true, ownership_timeout: :infinity)

    on_exit(fn -> Sandbox.stop_owner(pid) end)
    :ok
  end

  test "a million pieces over 500 sites: one partition, an index or an exact sort, the counts and the times" do
    ctx = KnowledgeScale.generate!(sites: @sites, pieces: @pieces, large: @large)
    IO.puts("knowledge scale: #{inspect(ctx.counts)}, written and built in #{inspect(ctx.ms)} ms")
    assert ctx.counts.pieces >= @pieces * 0.99 and ctx.counts.vectors == ctx.counts.pieces

    for {kind, who, actor} <- readers(ctx),
        {mode, opts} <- [words: [arms: ["words"]], hybrid: []] do
      times = KnowledgeScale.timed(actor, @times, opts)
      queries = KnowledgeScale.counted(actor, opts)
      plans = KnowledgeScale.plans(queries)
      named = Enum.reject(queries, &is_nil(&1.source))
      p95 = div(KnowledgeScale.percentile(times, 95), 1000)

      IO.puts(
        "#{kind} #{who} #{mode}: p50 #{div(KnowledgeScale.percentile(times, 50), 1000)} ms, " <>
          "p95 #{p95} ms, #{length(named)} queries"
      )

      for plan <- plans,
          do: IO.puts("  #{Float.round(plan.ms, 1)} ms, #{plan.blocks} blocks: #{shape(plan)}")

      assert length(named) == queries(kind, mode)
      assert p95 < budget(kind, mode), "#{kind} #{who} #{mode}: p95 #{p95} ms"

      for plan <- plans do
        partitions = plan.scans |> Enum.map(& &1.relation) |> Enum.filter(&partitioned?/1)
        assert partitions |> MapSet.new(&partition/1) |> MapSet.size() <= 1, shape(plan)

        # On a smaller run (`KNOWLEDGE_SCALE_PIECES`) a partition can be cheaper read whole.
        refute (kind == :large or @pieces >= 1_000_000) and
                 Enum.any?(plan.scans, &(&1.node == "Seq Scan" and &1.relation in partitions)),
               shape(plan)
      end

      # A site of a few thousand pieces may read them by its memories' index, as cheap there.
      words = Enum.find(plans, &(&1.sql =~ "@@ to_tsquery"))
      if kind == :large, do: assert(Enum.any?(words.scans, &(&1.method == "gin")), shape(words))

      if mode == :hybrid do
        meaning = Enum.find(plans, &(&1.sql =~ "mishka_automation_knowledge_vectors"))
        hnsw? = Enum.any?(meaning.scans, &(&1.method == "hnsw"))
        assert hnsw? == (kind == :large), shape(meaning)
      end
    end
  end

  test "a space finds its pieces beside 30,000 closer vectors of another site, on either path" do
    site = MishkaCmsCore.Test.Factory.create_site!()

    admin =
      MishkaCmsCore.Test.Factory.create_user_with_permissions!(
        ["admin:dashboard:automation:*"],
        site_id: site.id
      )

    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(site.id)
    MishkaAutomation.Test.Knowledge.stub_embedder(site, KnowledgeScale.concepts())

    # The statistics are of the time before the other site came, as after an import.
    vector =
      KnowledgeScale.indexed_after(fn ->
        KnowledgeScale.neighbours!(site.id, mine: 2_000, theirs: 1)
        analyze!()
        KnowledgeScale.neighbours!(site.id, theirs: 30_000)
      end)

    {:ok, reader} = Reader.new(admin)
    small = Spaces.live(site.id)

    for {space, path} <- [
          {small, :exact},
          {%{small | embedded: Meaning.exact_up_to() + 1}, :index}
        ] do
      assert Meaning.path(space, reader) == path
      _warm = KnowledgeScale.nearest(reader, space, vector, 50)
      {us, found} = :timer.tc(fn -> KnowledgeScale.nearest(reader, space, vector, 50) end)

      IO.puts(
        "beside 30,000 closer vectors, #{path}: #{length(found)} of 50, #{div(us, 1000)} ms"
      )

      assert length(found) == 50 and us < 300_000
    end
  end

  defp analyze! do
    for table <- ~w(pieces vectors items),
        do: MishkaAutomation.Repo.query!("ANALYZE mishka_automation_knowledge_#{table}")
  end

  defp readers(ctx) do
    [
      {:large, :admin, ctx.large.admin},
      {:large, :member, ctx.large.member},
      {:middle, :admin, ctx.middle.admin},
      {:small, :admin, ctx.small.admin}
    ]
  end

  # The queries: five by words and seven in hybrid mode, on every site (the "Looked in" counts
  # are a window of the ranking query, #248).
  defp queries(_kind, :words), do: 5
  defp queries(_kind, :hybrid), do: 7

  # The budgets of the 95th percentile, in ms (#248, `docs/knowledge.md` "Measured"). On the
  # owner's laptop under other work (load 3 to 15) the large site measured 180 to 245 by words
  # and 190 to 420 in hybrid mode, the rest of a hybrid search being the HNSW pages read from disk
  # when they left memory; the budgets are about half as much again, so a loaded laptop passes and
  # the shape before #248 (1,000 to 1,100 ms) fails. The others measured under 40 ms and keep 100.
  defp budget(:large, :words), do: 400
  defp budget(:large, :hybrid), do: 600
  defp budget(_kind, _mode), do: 100

  defp partitioned?(nil), do: false

  defp partitioned?(relation),
    do: relation =~ ~r/^mishka_automation_knowledge_(pieces|vectors)_p\d+$/

  defp partition(relation), do: relation |> String.split("_p") |> List.last()

  defp shape(plan),
    do:
      Enum.map_join(
        plan.scans,
        ", ",
        &"#{&1.node} #{&1.relation || &1.index}#{&1.method && " (#{&1.method})"}"
      )
end
