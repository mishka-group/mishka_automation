# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.SearchBenchTest do
  @moduledoc """
  The speed bar of search (#232, #236): on a site of 10,000 pieces, by words alone and in hybrid
  mode with every piece embedded at a size with an HNSW index (384, on the test embedder). Its
  corpus is drawn by Zipf's law from 3,000 words, as real text is.

  What it holds, so it never fails on a slow moment (#245):

    * the work, exactly: the queries (five by words, seven in hybrid mode, though a question
      matches more pieces than an arm answers: the words arm counts them per scope in its ranking
      query, #248), and each read of the pieces or the vectors reads one partition and can be answered
      without reading it whole, the words arm through the GIN index
      (`MishkaAutomation.Test.KnowledgeScale.plans/2`);
    * the time, with a margin: the median of ten searches after one warm one, read from the
      search's own span (`MishkaAutomation.Knowledge.Search.span_event/0`), under 150 ms. The bar
      is 50 ms, and the owner's Mac answers in 20 to 45 ms; the margin of three is for a shared
      CI runner, so only a search that does far more work than it should fails it. The times are
      printed.

  Tagged `:bench`: it runs on CI (`CI` set) and is left out locally unless asked:

      mix test test/mishka_automation/knowledge/search_bench_test.exs --include bench
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.{Knowledge, KnowledgeItem, KnowledgePiece, KnowledgeVector}
  alias MishkaAutomation.Knowledge.Reader
  alias MishkaAutomation.Test.{KnowledgeScale, KnowledgeStubEmbedder}

  @moduletag :bench
  @moduletag timeout: 300_000

  # A vocabulary of 3,000 made-up words, drawn by Zipf's law (the n-th word about 1/n as often as
  # the first), as the words of real text are: a common word is in many pieces, a rare one in few.
  @vocabulary KnowledgeScale.vocabulary()
  @weights Enum.scan(1..3000, 0.0, fn rank, sum -> sum + 1 / rank end)

  setup :automation_site

  test "a search of a site of 10,000 pieces: five queries, one partition, the GIN index, and the time",
       %{site: site, admin: admin} do
    corpus!(site, admin)
    held!(admin, [arms: ["words"]], 5, "search of 10,000 pieces")
  end

  test "a hybrid search of a site of 10,000 embedded pieces: seven queries, one partition, and the time",
       %{site: site, admin: admin} do
    corpus!(site, admin)

    # A size with an HNSW index (384): the test embedder's 383 concepts, one word each, and its
    # constant. The vectors are written as its embed job writes them, in bulk, and indexed after:
    # the test's transaction has two minutes, which the index took most of row by row.
    space = stub_embedder(site, KnowledgeScale.concepts())
    assert space.dimensions == 384 and KnowledgeVector.indexed?(384)
    concepts = space.settings["concepts"]

    vectors =
      KnowledgePiece
      |> Ash.Query.select([:id, :text])
      |> Ash.read!(tenant: site.id, authorize?: false)
      |> Enum.map(fn piece ->
        %{
          space_id: space.id,
          piece_id: piece.id,
          dimensions: 384,
          embedding: KnowledgeStubEmbedder.vector(piece.text, concepts)
        }
      end)

    assert %{status: :success} =
             KnowledgeScale.indexed_after(fn ->
               Ash.bulk_create(vectors, KnowledgeVector, :keep,
                 tenant: site.id,
                 authorize?: false,
                 return_records?: false,
                 batch_size: 1000
               )
             end)

    MishkaAutomation.Repo.query!("ANALYZE mishka_automation_knowledge_vectors")
    {:ok, reader} = Reader.new(admin)
    assert {:ok, %{mode: :hybrid}} = Knowledge.search(KnowledgeScale.question(1), reader)
    held!(admin, [], 7, "hybrid search of 10,000 pieces")
  end

  defp held!(admin, opts, count, label) do
    queries = KnowledgeScale.counted(admin, opts)
    assert queries |> Enum.reject(&is_nil(&1.source)) |> length() == count

    # A sequential scan priced out, as in `plans_test.exs`: the bench site is alone in its
    # partition, where reading it whole is the cheap plan; on a shared partition it is not.
    plans = KnowledgeScale.plans(queries, [{"enable_seqscan", "off"}])
    words = Enum.find(plans, &(&1.sql =~ "@@ to_tsquery"))
    assert Enum.any?(words.scans, &(&1.method == "gin"))

    for %{scans: scans} <- plans do
      partitions =
        for %{relation: relation} <- scans,
            is_binary(relation),
            relation =~ ~r/^mishka_automation_knowledge_(pieces|vectors)_p\d+$/,
            uniq: true,
            do: relation |> String.split("_p") |> List.last()

      assert Enum.count_until(partitions, 2) <= 1, inspect(scans)

      refute Enum.any?(
               scans,
               &(&1.node == "Seq Scan" and is_binary(&1.relation) and
                   &1.relation =~ ~r/_knowledge_(pieces|vectors)/)
             ),
             inspect(scans)
    end

    times = KnowledgeScale.timed(admin, 10, opts)
    IO.puts("#{label}: #{inspect(times)} µs")
    assert KnowledgeScale.percentile(times, 50) < 150_000
  end

  # A site of 50 notes and 10,000 pieces, analysed.
  defp corpus!(site, admin) do
    {:ok, memory} = Knowledge.site_memory(site.id)

    :rand.seed(:exsss, {1, 2, 3})
    for at <- 1..50, do: note!(memory, title: "Note #{at}", text: zipf(60), actor: admin)
    index!(site)

    items = Ash.read!(KnowledgeItem, tenant: site.id, authorize?: false)

    items
    |> Enum.flat_map(fn item -> for place <- 2..201, do: piece(item, place) end)
    |> Ash.bulk_create(KnowledgePiece, :keep,
      tenant: site.id,
      authorize?: false,
      return_records?: false,
      batch_size: 1000
    )

    assert Ash.count!(KnowledgePiece, tenant: site.id, authorize?: false) >= 10_000
    MishkaAutomation.Repo.query!("ANALYZE mishka_automation_knowledge_pieces")
    MishkaAutomation.Repo.query!("ANALYZE mishka_automation_knowledge_items")
  end

  defp piece(item, place) do
    text = zipf(60)

    %{
      item_id: item.id,
      memory_id: item.memory_id,
      place: place,
      text: text,
      title: item.title,
      heading_path: [],
      tokens: 78,
      overlap: 0,
      hash: :crypto.hash(:sha256, "#{item.id}#{place}") |> Base.encode16(case: :lower),
      language: "en",
      search_config: "english",
      scope: :site,
      reach: []
    }
  end

  defp zipf(count) do
    total = List.last(@weights)

    Enum.map_join(1..count, " ", fn _at ->
      draw = :rand.uniform() * total
      Enum.at(@vocabulary, Enum.find_index(@weights, &(&1 >= draw)) || 2999)
    end)
  end
end
