# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.SpikeTest do
  @moduledoc """
  The ground work of Knowledge (#229), answered from running code: what `mix ash.codegen` writes
  for a table partitioned by site with vectors of any size and a weighted full text column, how
  Postgres plans a filtered search on it, and the shape `ReqLLM.embed/3` answers. The pieces'
  half now lives in `MishkaAutomation.KnowledgePiece` (#231, `index_test.exs`); the tests stay as
  the pin on AshPostgres and pgvector until `KnowledgeVector` (#236) takes the vector half.
  """
  use MishkaAutomation.Test.Case, async: true

  @moduletag :spike

  require Ash.Query

  alias MishkaAutomation.Knowledge.Pgvector
  alias MishkaAutomation.Test.KnowledgeSpike.Row

  @table "mishka_automation_knowledge_spike_rows"

  defp row!(site, attrs) do
    Row
    |> Ash.Changeset.for_create(:create, attrs, tenant: site.id)
    |> Ash.create!()
  end

  defp partition(site) do
    %{rows: [[name]]} =
      MishkaAutomation.Repo.query!(
        "SELECT tableoid::regclass::text FROM #{@table} WHERE site_id = $1 LIMIT 1",
        [Ecto.UUID.dump!(site.id)]
      )

    name
  end

  defp vector(list) do
    {:ok, vector} = Ash.Vector.new(list)
    vector
  end

  defp explain(sql, params) do
    %{rows: rows} = MishkaAutomation.Repo.query!("EXPLAIN " <> sql, params)
    Enum.map_join(rows, "\n", &hd/1)
  end

  describe "the table mix ash.codegen writes" do
    test "is partitioned by site, eight ways, and a site's rows land in its own partition" do
      %{rows: [[strategy, parts]]} =
        MishkaAutomation.Repo.query!(
          "SELECT p.partstrat::text, (SELECT count(*) FROM pg_inherits i WHERE i.inhparent = c.oid)
           FROM pg_partitioned_table p JOIN pg_class c ON c.oid = p.partrelid WHERE c.relname = $1",
          [@table]
        )

      assert {strategy, parts} == {"h", 8}

      sites = for _ <- 1..12, do: create_site!()
      for site <- sites, do: row!(site, %{heading: "h", body: "b"})

      by_partition = Enum.group_by(sites, &partition/1)
      assert map_size(by_partition) > 1

      for {name, [site | _]} <- by_partition do
        assert String.starts_with?(name, @table <> "_p")
        assert [%{site_id: site_id}] = Ash.read!(Row, tenant: site.id)
        assert site_id == site.id
      end
    end

    test "holds its primary key and identities, which AshPostgres can neither name nor upsert on" do
      site = create_site!()
      other = create_site!()
      first = row!(site, %{heading: "Refunds", body: "14 days"})

      assert {:error, %Ash.Error.Unknown{} = error} =
               Row
               |> Ash.Changeset.for_create(:create, %{heading: "Refunds"}, tenant: site.id)
               |> Ash.create()

      assert Exception.message(error) =~ ~r/#{@table}_p\d+_site_id_heading_idx/
      assert %{heading: "Refunds"} = row!(other, %{heading: "Refunds"})

      assert {:error, %Ash.Error.Unknown{} = upsert} =
               Row
               |> Ash.Changeset.for_create(:upsert, %{heading: "Refunds", body: "ten days"},
                 tenant: site.id
               )
               |> Ash.create()

      assert Exception.message(upsert) =~ "cannot retrieve a system column"
      assert [%{id: id, body: "14 days"}] = Ash.read!(Row, tenant: site.id)
      assert id == first.id

      %{rows: [[key]]} =
        MishkaAutomation.Repo.query!(
          "SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conrelid = $1::text::regclass AND contype = 'p'",
          [@table]
        )

      assert key == "PRIMARY KEY (id, site_id)"
    end

    test "keeps a weighted tsvector in the row's own config, on a bulk create too" do
      site = create_site!()

      %Ash.BulkResult{status: :success, records: [english, simple]} =
        Ash.bulk_create!(
          [
            %{
              heading: "Billing > Refunds",
              body: "A refund takes fourteen days.",
              search_config: "english"
            },
            %{heading: "Shipping", body: "Parcels leave on Mondays.", search_config: "simple"}
          ],
          Row,
          :create,
          tenant: site.id,
          return_records?: true,
          sorted?: true
        )

      assert [%Postgrex.Lexeme{} | _] = english.search

      assert Enum.any?(
               english.search,
               &(&1.word == "refund" and match?([{_, :A} | _], &1.positions))
             )

      assert Enum.any?(simple.search, &(&1.word == "parcels"))

      [ranked] =
        Row
        |> Ash.Query.filter(id == ^english.id)
        |> Ash.Query.load(rank: %{query: "refund"})
        |> Ash.read!(tenant: site.id)

      assert ranked.rank > 0

      english
      |> Ash.Changeset.for_update(:update, %{body: "Returns are free."})
      |> Ash.update!(tenant: site.id)

      [reread] = Ash.read!(Ash.Query.filter(Row, id == ^english.id), tenant: site.id)
      assert Enum.any?(reread.search, &(&1.word == "free"))
      refute Enum.any?(reread.search, &(&1.word == "fourteen"))
    end
  end

  describe "a filtered nearest neighbour search" do
    setup do
      large = create_site!()
      small = create_site!()

      vectors =
        for i <- 1..1_500,
            do: %{
              dimensions: 3,
              embedding: [i / 1_500, :math.sin(i), :math.cos(i)],
              heading: "l#{i}"
            }

      Ash.bulk_create!(vectors, Row, :create, tenant: large.id, return_records?: false)

      Ash.bulk_create!(
        for(i <- 1..8, do: %{dimensions: 3, embedding: [1.0, i / 8, 0.5], heading: "s#{i}"}),
        Row,
        :create,
        tenant: small.id,
        return_records?: false
      )

      MishkaAutomation.Repo.query!("ANALYZE #{@table}")
      %{large: large, small: small}
    end

    @nearest """
    SELECT id FROM #{@table}
    WHERE site_id = $1 AND dimensions = 3
    ORDER BY (embedding::halfvec(3)) <=> ($2::vector::halfvec(3)) LIMIT 5
    """

    test "reads one partition, and the HNSW index for a large site", %{large: large} do
      plan = explain(@nearest, [Ecto.UUID.dump!(large.id), vector([0.5, 0.1, 0.9])])

      assert plan =~ "#{@table}_p"
      assert plan |> String.split("on #{@table}_p") |> length() == 2
      assert plan =~ "embedding_idx"
    end

    test "sorts the few rows of a small site exactly", %{small: small} do
      plan = explain(@nearest, [Ecto.UUID.dump!(small.id), vector([0.5, 0.1, 0.9])])

      assert plan =~ "Sort"
      assert plan |> String.split("on #{@table}_p") |> length() == 2
      refute plan =~ "embedding_idx"
    end

    test "answers the nearest rows through Ash's own sort", %{small: small} do
      nearest =
        Row
        |> Ash.Query.filter(dimensions == 3)
        |> Ash.Query.load(distance_3: %{query: [1.0, 0.125, 0.5]})
        |> Ash.Query.sort(distance_3: {%{query: [1.0, 0.125, 0.5]}, :asc})
        |> Ash.Query.limit(2)
        |> Ash.read!(tenant: small.id)

      assert [%{heading: "s1", distance_3: distance} | _] = nearest
      assert distance < 0.001
    end
  end

  describe "pgvector on install" do
    test "is installed, and a server without it stops with one sentence" do
      %{rows: [[version]]} =
        MishkaAutomation.Repo.query!(
          "SELECT extversion FROM pg_extension WHERE extname = 'vector'"
        )

      assert version =~ ~r/^\d+\.\d+/

      [_, sql] = Regex.run(~r/^execute\((".*")\)$/s, Pgvector.install(0))

      {missing, _} =
        sql |> String.replace("'vector'", "'not_a_vector_package'") |> Code.eval_string()

      assert {:error, %Postgrex.Error{postgres: %{message: message, hint: hint}}} =
               MishkaAutomation.Repo.query(missing)

      assert message == Pgvector.missing_sentence()
      assert hint =~ "pgvector"
    end
  end

  describe "ReqLLM.embed/3" do
    test "answers vectors and their tokens, and llm_db the size and the price per token" do
      Req.Test.stub(__MODULE__, fn conn ->
        Req.Test.json(conn, %{
          "object" => "list",
          "data" => [
            %{"object" => "embedding", "index" => 0, "embedding" => [0.1, 0.2, 0.3]},
            %{"object" => "embedding", "index" => 1, "embedding" => [0.3, 0.2, 0.1]}
          ],
          "model" => "text-embedding-3-small",
          "usage" => %{"prompt_tokens" => 12, "total_tokens" => 12}
        })
      end)

      assert {:ok, %{embedding: [[0.1, 0.2, 0.3], [0.3, 0.2, 0.1]], usage: usage}} =
               ReqLLM.embed("openai:text-embedding-3-small", ["refunds", "shipping"],
                 api_key: "sk-stub",
                 return_usage: true,
                 req_http_options: [plug: {Req.Test, __MODULE__}]
               )

      assert usage.input_tokens == 12
      assert is_float(usage.total_cost)

      {:ok, model} = LLMDB.model("openai:text-embedding-3-small")
      assert model.capabilities.embeddings.default_dimensions == 1536
      assert usage.input_tokens * model.cost.input / 1_000_000 > 0
    end
  end
end
