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
    * the meaning arm sorts a small space exactly (`path/2` is `:exact`) and reads the HNSW
      index of a large one (`:index`), past `exact_up_to/0` vectors;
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

  alias MishkaAutomation.Knowledge.{Reader, Spaces}
  alias MishkaAutomation.Knowledge.Retriever.Meaning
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

      assert length(partitions) == 1, plan.sql

      refute whole? and
               Enum.any?(scans, &(&1.node == "Seq Scan" and named?(&1.relation, "knowledge_"))),
             inspect(scans)
    end
  end

  defp named?(name, part), do: is_binary(name) and String.contains?(name, part)

  test "by words: five queries, each on one partition", ctx do
    {queries, plans} = searched(ctx.admin, [arms: ["words"]], @no_scans)
    assert length(queries) == 5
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
             personal: 0
           }

    {_queries, [ranked | _plans]} = searched(ctx.admin, arms: ["words"])
    assert ranked.sql =~ "to_tsquery('english', " and ranked.sql =~ "OVER ()"
    refute ranked.sql =~ "regconfig"
  end

  test "a small space is sorted exactly: seven queries, no HNSW scan", ctx do
    {:ok, reader} = Reader.new(ctx.admin)
    assert Meaning.path(Spaces.live(ctx.site.id), reader) == :exact

    {queries, plans} = searched(ctx.admin, [])
    assert length(queries) == 7
    one_partition!(plans)
    meaning = Enum.find(plans, &(&1.sql =~ "mishka_automation_knowledge_vectors"))
    assert meaning.sql =~ "mishka_automation_knowledge_pieces"
    refute Enum.any?(meaning.scans, &(&1.method == "hnsw"))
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
