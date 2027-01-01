# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.PlansTest do
  @moduledoc """
  The plans and the queries of a search, held on a few rows in the default run (#245), so the
  shapes the million-piece `:scale` test measured (`scale_test.exs`) cannot drift unseen. The
  plans are read with sequential scans priced out (`enable_seqscan = off`), which shows the plan
  a large table gets from the same query: what is held is that the query can be answered that
  way, not which one the planner picks for twenty rows.

    * each read of the pieces and the vectors names one partition, and none reads one whole;
    * which index the words arm reads is held on the million pieces of the `:scale` test (the
      GIN index): on four hundred rows of one memory the memory's own index is the cheaper one,
      whatever is priced out;
    * the meaning arm sorts a small space exactly (`path/2` is `:exact`), by a distance no index
      is built on, so no statistics and no price make the planner read the HNSW index there; it
      reads the index of a large one (`:index`), past `exact_up_to/0` vectors;
    * a site whose partition holds a site with closer vectors finds its own pieces on either path,
      also where a scan of the index ends among the other site's;
    * the queries: five by words, seven in hybrid mode on either path, past the transaction of
      search's settings (`MishkaAutomation.Knowledge.Retriever.planned/2`), however many pieces
      match: the words arm counts "Looked in" in its ranking query and names each text search
      config as a literal, so the question's `to_tsquery` is a constant of the plan (#248).
  """

  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.{
    Knowledge,
    KnowledgeItem,
    KnowledgePiece,
    KnowledgeSpace,
    KnowledgeVector
  }

  alias MishkaAutomation.Knowledge.{Question, Reader, Retriever, Search, Spaces}
  alias MishkaAutomation.Knowledge.Retriever.{Meaning, Words}
  alias MishkaAutomation.Test.{KnowledgeScale, KnowledgeStubEmbedder}

  @no_scans [{"enable_seqscan", "off"}, {"enable_indexscan", "off"}]
  @no_sorts [{"enable_seqscan", "off"}, {"enable_sort", "off"}]

  setup :automation_site

  setup %{site: site, admin: admin} do
    {:ok, memory} = Knowledge.site_memory(site.id)

    # A size with an HNSW index (384), so either path can be taken.
    space = stub_embedder(site, KnowledgeScale.concepts())
    for at <- 1..5, do: note!(memory, title: "Note #{at}", text: text(at), actor: admin)
    index!(site)
    pieces!(site)
    vectors!(site, space)

    other = create_site!()
    {:ok, other_memory} = Knowledge.site_memory(other.id)

    other_admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    note!(other_memory, title: "There", text: text(9), actor: other_admin)
    index!(other)

    for table <- ~w(pieces vectors items memories),
        do: MishkaAutomation.Repo.query!("ANALYZE mishka_automation_knowledge_#{table}")

    %{space: space}
  end

  # Four hundred more pieces of the site's notes, as the index job keeps them, each of 60 words
  # drawn as `MishkaAutomation.Test.KnowledgeScale` draws them, so a question's words match a few.
  defp pieces!(site) do
    :rand.seed(:exsss, {3, 2, 1})

    for item <- Ash.read!(KnowledgeItem, tenant: site.id, authorize?: false),
        place <- 10..89 do
      %{
        item_id: item.id,
        memory_id: item.memory_id,
        place: place,
        text: text(place),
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
    |> Ash.bulk_create(KnowledgePiece, :keep,
      tenant: site.id,
      authorize?: false,
      return_records?: false,
      batch_size: 1000
    )
  end

  # Every piece's vector, written as the embed job writes them, in bulk.
  defp vectors!(site, space) do
    KnowledgePiece
    |> Ash.Query.select([:id, :text])
    |> Ash.read!(tenant: site.id, authorize?: false)
    |> Enum.map(fn piece ->
      %{
        space_id: space.id,
        piece_id: piece.id,
        dimensions: 384,
        embedding: KnowledgeStubEmbedder.vector(piece.text, space.settings["concepts"])
      }
    end)
    |> Ash.bulk_create(KnowledgeVector, :keep,
      tenant: site.id,
      authorize?: false,
      return_records?: false,
      batch_size: 1000
    )
  end

  defp text(_at) do
    words = KnowledgeScale.vocabulary()

    Enum.map_join(1..60, " ", fn _word ->
      Enum.at(words, floor(:math.pow(3000, :rand.uniform())) - 1)
    end)
  end

  defp searched(admin, opts, settings \\ []) do
    queries = queries_of(admin, opts)
    {Enum.reject(queries, &is_nil(&1.source)), KnowledgeScale.plans(queries, settings)}
  end

  defp queries_of(admin, opts) do
    {:ok, reader} = Reader.new(admin)
    {:ok, _warm} = Knowledge.search(KnowledgeScale.question(1), reader, opts)
    test = self()
    repo = Application.fetch_env!(:mishka_cms_core, :repo)
    handler = "plans-#{inspect(test)}"

    :telemetry.attach(
      handler,
      repo.config()[:telemetry_prefix] ++ [:query],
      fn _event, _measurements, metadata, _config ->
        if self() == test,
          do:
            send(
              test,
              {:plan_query,
               %{source: metadata[:source], sql: metadata.query, params: metadata.params}}
            )
      end,
      nil
    )

    {:ok, _result} = Knowledge.search(KnowledgeScale.question(2), reader, opts)
    :telemetry.detach(handler)
    received([])
  end

  defp received(queries) do
    receive do
      {:plan_query, query} -> received([query | queries])
    after
      0 -> Enum.reverse(queries)
    end
  end

  defp one_partition!(plans, whole? \\ false) do
    for %{scans: scans} = plan <- plans do
      partitions =
        for %{relation: relation} <- scans,
            is_binary(relation),
            relation =~ ~r/^mishka_automation_knowledge_(pieces|vectors)_p\d+$/,
            uniq: true,
            do: relation |> String.split("_p") |> List.last()

      assert match?([_], partitions), plan.sql

      refute whole? and
               Enum.any?(scans, &(&1.node == "Seq Scan" and named?(&1.relation, "knowledge_"))),
             inspect(scans)
    end
  end

  defp named?(name, part), do: is_binary(name) and String.contains?(name, part)

  test "by words: five queries, each on one partition", ctx do
    {queries, plans} = searched(ctx.admin, [arms: ["words"]], @no_scans)
    assert [_, _, _, _, _] = queries
    one_partition!(plans, true)
  end

  test "by words, past the pieces an arm answers: every scope's matches counted in the ranking query, each config a literal",
       ctx do
    {:ok, reader} = Reader.new(ctx.admin)
    word = Enum.at(KnowledgeScale.vocabulary(), 0)

    %{rows: [[matches]]} =
      MishkaAutomation.Repo.query!(
        "SELECT count(*) FROM mishka_automation_knowledge_pieces WHERE site_id = $1::uuid AND search @@ to_tsquery('english', $2)",
        [Ecto.UUID.dump!(ctx.site.id), word]
      )

    assert matches > MishkaAutomation.Settings.SiteLimits.knowledge_candidates(ctx.site.id)

    {{:ok, result}, tables} = queries(fn -> Knowledge.search(word, reader, arms: ["words"]) end)
    assert length(Enum.reject(tables, &is_nil/1)) == 5

    assert result.looked_in == %{
             step: 0,
             run: 0,
             workflow: 0,
             project: 0,
             site: matches,
             repository: 0,
             personal: 0
           }

    {_queries, [ranked | _plans]} = searched(ctx.admin, arms: ["words"])
    assert ranked.sql =~ "to_tsquery('english', " and ranked.sql =~ "OVER ()"
    refute ranked.sql =~ "regconfig"
  end

  test "by words, past four times the arm's limit: the best of the ts_rank candidates by ts_rank_cd are the best of every match",
       ctx do
    {:ok, reader} = Reader.new(ctx.admin)
    base = Search.base(reader, %{memory_ids: reader.memory_ids, widest: :site})
    site = Ecto.UUID.dump!(ctx.site.id)

    compared =
      for at <- 1..20 do
        question = at |> KnowledgeScale.question() |> Question.new()
        words = String.split(question.words)

        {:ok, %{pieces: pieces}} =
          Retriever.planned(ctx.site.id, fn ->
            Words.retrieve(base, question, %{limit: 3, reader: reader})
          end)

        %{rows: [[matches]]} =
          MishkaAutomation.Repo.query!(
            "SELECT count(*) FROM mishka_automation_knowledge_pieces WHERE site_id = $1 AND search @@ to_tsquery('english', $2)",
            [site, question.tsquery]
          )

        %{rows: best} =
          MishkaAutomation.Repo.query!(
            """
            SELECT id FROM mishka_automation_knowledge_pieces
            WHERE site_id = $1 AND search @@ to_tsquery('english', $2)
            ORDER BY ts_rank_cd(search, to_tsquery('english', $2), 32) *
              power((SELECT count(*) FILTER (WHERE search @@ to_tsquery('english', w))::float8 / greatest(1, count(*) FILTER (WHERE numnode(to_tsquery('english', w)) > 0)) FROM unnest($3::text[]) w), 2) DESC, item_id, place
            LIMIT 3
            """,
            [site, question.tsquery, words]
          )

        if matches > 12,
          do: assert(Enum.map(pieces, &Ecto.UUID.dump!(&1.id)) == List.flatten(best))

        matches > 12
      end

    assert Enum.count(compared, & &1) >= 5
  end

  test "the words arm prices nested loops out for its ranking query only, then puts the setting back",
       ctx do
    {:ok, reader} = Reader.new(ctx.admin)
    base = Search.base(reader, %{memory_ids: reader.memory_ids, widest: :site})
    question = Question.new(Enum.at(KnowledgeScale.vocabulary(), 0))

    for was <- ["on", "off"] do
      assert Retriever.planned(ctx.site.id, fn ->
               MishkaAutomation.Repo.query!("SELECT set_config('enable_nestloop', $1, true)", [
                 was
               ])

               {:ok, _answer} = Words.retrieve(base, question, %{limit: 5, reader: reader})
               MishkaAutomation.Repo.query!("SELECT current_setting('enable_nestloop')").rows
             end) == [[was]]
    end

    {_queries, plans} = searched(ctx.admin, arms: ["words"])
    ranked = Enum.find(plans, &(&1.sql =~ "row_number() OVER"))
    assert Enum.any?(ranked.scans, &(&1.relation =~ "mishka_automation_knowledge_pieces_p"))
  end

  test "every partition of the pieces keeps its tsvector in the row (storage MAIN)" do
    %{rows: rows} =
      MishkaAutomation.Repo.query!("""
      SELECT c.relname, a.attstorage FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid
      WHERE c.relkind IN ('r', 'p') AND c.relname ~ '^mishka_automation_knowledge_pieces(_p[0-9]+)?$'
        AND a.attname = 'search'
      """)

    assert length(rows) == MishkaAutomation.Knowledge.Partitions.count() + 1
    assert Enum.all?(rows, fn [_table, storage] -> storage == "m" end), inspect(rows)
  end

  test "a small space is sorted exactly: seven queries, no HNSW scan", ctx do
    {:ok, reader} = Reader.new(ctx.admin)
    assert Meaning.path(Spaces.live(ctx.site.id), reader) == :exact

    # With every other way priced out the planner still has no index to read for its order.
    for priced <- [[], @no_sorts] do
      {queries, plans} = searched(ctx.admin, [], priced)
      assert length(queries) == 7
      one_partition!(plans)
      meaning = Enum.find(plans, &(&1.sql =~ "mishka_automation_knowledge_vectors"))
      assert meaning.sql =~ "mishka_automation_knowledge_pieces"
      refute Enum.any?(meaning.scans, &(&1.method == "hnsw")), inspect(meaning.scans)
    end
  end

  test "a site finds its own pieces when the closest vectors of its partition are another site's",
       ctx do
    # A scan reads all it saw on its way, so the others are more than it sees.
    asked =
      KnowledgeScale.indexed_after(fn ->
        KnowledgeScale.neighbours!(ctx.site.id, theirs: 3_000)
      end)

    # It ends after 100 vectors, as one of a large partition does after 20,000.
    for {name, value} <- [{"hnsw.max_scan_tuples", "100"} | @no_sorts],
        do: MishkaAutomation.Repo.query!("SELECT set_config($1, $2, true)", [name, value])

    space = Spaces.live(ctx.site.id)
    large = %{space | embedded: Meaning.exact_up_to() + 1}

    for {space, path, reads} <- [{space, :exact, 2}, {large, :index, 3}] do
      {:ok, reader} = Reader.new(ctx.admin)
      assert Meaning.path(space, reader) == path

      {found, tables} = queries(fn -> KnowledgeScale.nearest(reader, space, asked, 50) end)
      assert length(found) == 50, "#{path} found #{length(found)} of 50"
      assert Enum.all?(found, &(&1.site_id == ctx.site.id))
      assert Enum.count(tables, &(to_string(&1) =~ "mishka_automation_knowledge_")) == reads
    end
  end

  test "a large space reads its HNSW index: seven queries, one partition", ctx do
    KnowledgeSpace
    |> Ash.get!(ctx.space.id, tenant: ctx.site.id, authorize?: false)
    |> Ash.Seed.update!(%{embedded: Meaning.exact_up_to() + 1})

    Spaces.forget(ctx.site.id)
    {:ok, reader} = Reader.new(ctx.admin)
    assert Meaning.path(Spaces.live(ctx.site.id), reader) == :index

    {queries, plans} = searched(ctx.admin, [], @no_sorts)
    assert length(queries) == 7
    one_partition!(plans, true)
    meaning = Enum.find(plans, &(&1.sql =~ "mishka_automation_knowledge_vectors"))
    refute meaning.sql =~ "mishka_automation_knowledge_pieces"
    assert Enum.any?(meaning.scans, &(&1.method == "hnsw")), inspect(meaning.scans)
  end
end
