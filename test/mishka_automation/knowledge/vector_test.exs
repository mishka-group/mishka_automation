# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.VectorTest do
  @moduledoc """
  The vectors' table (`MishkaAutomation.KnowledgeVector`, #236) as `mix ash.codegen` writes it
  and Postgres plans it, the pin on AshPostgres and pgvector the #229 spike held: hash partitions
  by site, a primary key with the site in it, a taken key AshPostgres cannot name, the query the
  meaning arm sends reading the HNSW index of its size, and pgvector on install.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge

  require Ash.Query

  alias MishkaAutomation.{Knowledge, KnowledgeVector}
  alias MishkaAutomation.Knowledge.Pgvector

  @table "mishka_automation_knowledge_vectors"

  setup :automation_site

  test "a model is asked for a smaller size only when its own is not kept" do
    assert Enum.map([nil, 768, 1536, 4000], &KnowledgeVector.asked_size/1) == [nil, nil, nil, nil]
    assert KnowledgeVector.asked_size(4001) == 3072
    assert KnowledgeVector.indexed?(KnowledgeVector.asked_size(4096))
  end

  defp embedded!(site, admin, concepts) do
    {:ok, memory} = Knowledge.site_memory(site.id)
    space = stub_embedder(site, concepts)
    note!(memory, title: "Refunds", text: "A refund takes fourteen days.", actor: admin)
    index!(site)
    embed!(site)
    space
  end

  test "is partitioned by site, eight ways, with the site in its primary key", %{
    site: site,
    admin: admin
  } do
    %{rows: [[strategy, parts]]} =
      MishkaAutomation.Repo.query!(
        "SELECT p.partstrat::text, (SELECT count(*) FROM pg_inherits i WHERE i.inhparent = c.oid)
         FROM pg_partitioned_table p JOIN pg_class c ON c.oid = p.partrelid WHERE c.relname = $1",
        [@table]
      )

    assert {strategy, parts} == {"h", 8}

    %{rows: [[key]]} =
      MishkaAutomation.Repo.query!(
        "SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conrelid = $1::text::regclass AND contype = 'p'",
        [@table]
      )

    assert key == "PRIMARY KEY (id, site_id)"

    embedded!(site, admin, [["refund"]])

    %{rows: [[partition]]} =
      MishkaAutomation.Repo.query!(
        "SELECT DISTINCT tableoid::regclass::text FROM #{@table} WHERE site_id = $1",
        [Ecto.UUID.dump!(site.id)]
      )

    assert String.starts_with?(partition, @table <> "_p")
  end

  test "a second vector of a piece in one space is refused, under a name AshPostgres cannot match",
       %{site: site, admin: admin} do
    space = embedded!(site, admin, [["refund"]])
    [vector] = Ash.read!(KnowledgeVector, tenant: site.id, authorize?: false)

    assert {:error, %Ash.Error.Unknown{} = error} =
             KnowledgeVector
             |> Ash.Changeset.for_create(
               :keep,
               %{
                 space_id: space.id,
                 piece_id: vector.piece_id,
                 dimensions: 2,
                 embedding: [0.1, 0.2]
               },
               tenant: site.id,
               authorize?: false
             )
             |> Ash.create()

    assert Exception.message(error) =~
             ~r/"mishka_automation_knowledge_vect\w*_site_id_space_id_piece_id_idx\d*" \(unique_constraint\)/
  end

  test "the meaning arm's query reads its size's HNSW index, on the site's one partition",
       %{site: site, admin: admin} do
    concepts = for at <- 1..383, do: ["word#{at}"]
    space = embedded!(site, admin, concepts)
    assert space.dimensions == 384
    question = List.duplicate(0.1, 384)

    {:ok, query} =
      KnowledgeVector
      |> Ash.Query.for_read(:read, %{}, authorize?: false, tenant: site.id)
      |> Ash.Query.filter(site_id == ^site.id and space_id == ^space.id and dimensions == 384)
      |> Ash.Query.select([:id, :piece_id])
      |> Ash.Query.sort([{KnowledgeVector.distance(384), {%{query: question}, :asc}}])
      |> Ash.Query.limit(5)
      |> Ash.Query.data_layer_query()

    {sql, params} = MishkaAutomation.Repo.to_sql(:all, query)
    params = Enum.map(params, &dumped/1)

    MishkaAutomation.Repo.query!("SET LOCAL enable_seqscan = off")
    MishkaAutomation.Repo.query!("SET LOCAL enable_sort = off")
    %{rows: rows} = MishkaAutomation.Repo.query!("EXPLAIN " <> sql, params)
    plan = Enum.map_join(rows, "\n", &hd/1)

    assert plan =~ ~r/Index Scan using #{@table}_p\d_embedding_idx\d* on #{@table}_p\d/
    assert plan =~ "Order By: ((embedding)::halfvec(384) <=>"
    assert plan |> String.split(" on #{@table}_p") |> length() == 2
  end

  test "a size with no index is searched exactly, and says so", %{site: site, admin: admin} do
    space = embedded!(site, admin, [["refund"], ["shipping"]])

    refute KnowledgeVector.indexed?(3)
    assert KnowledgeVector.distance(3) == :distance
    assert KnowledgeVector.indexed?(1536) and KnowledgeVector.distance(1536) == :distance_1536

    assert [%{distance: distance}] =
             KnowledgeVector
             |> Ash.Query.filter(space_id == ^space.id)
             |> Ash.Query.load(distance: %{query: [1.0, 0.0, 0.05]})
             |> Ash.Query.sort(distance: {%{query: [1.0, 0.0, 0.05]}, :asc})
             |> Ash.read!(tenant: site.id, authorize?: false)

    assert distance < 0.001
  end

  test "pgvector is installed, and a server without it stops with one sentence" do
    %{rows: [[version]]} =
      MishkaAutomation.Repo.query!("SELECT extversion FROM pg_extension WHERE extname = 'vector'")

    assert version =~ ~r/^\d+\.\d+/

    [_, sql] = Regex.run(~r/^execute\((".*")\)$/s, Pgvector.install(0))

    {missing, _binding} =
      sql |> String.replace("'vector'", "'not_a_vector_package'") |> Code.eval_string()

    assert {:error, %Postgrex.Error{postgres: %{message: message, hint: hint}}} =
             MishkaAutomation.Repo.query(missing)

    assert message == Pgvector.missing_sentence()
    assert hint =~ "pgvector"
  end

  defp dumped(<<_::288>> = uuid), do: Ecto.UUID.dump!(uuid)
  defp dumped(value), do: value
end
