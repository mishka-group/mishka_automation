# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.KnowledgeScale do
  @moduledoc """
  Knowledge at the size of a large install (#245): `generate!/1` fills a database with sites,
  notes, pieces and their vectors in set-based SQL (no row passes through Elixir), and `timed/3`,
  `plans/2` and `counted/2` measure what a search does on it. The `:scale` test
  (`test/mishka_automation/knowledge/scale_test.exs`) runs them in its own transaction, so
  nothing stays.

  The sites, by default 500 with a million pieces in all:

    * `:large`, 200,000 pieces in its Site memory and five project memories (60% the site's, 8%
      each project's, with the project's scope), with an Automation admin, who reads all of it,
      and a member of the first project, who reads the site's notes and that project's;
    * `:small`, 100 pieces, and a quarter of the other sites as small;
    * `:middle`, 2,000 pieces;
    * the rest share what is left of the million evenly.

  Every site has a live embedding space of 384 (a size with an HNSW index) on the test embedder,
  and every piece a vector. A piece's text is 60 words drawn from 3,000 made-up words, the n-th
  about `1/n` as often as the first (the log-uniform draw `floor(3000 ^ random())`, close to
  Zipf's law), as the words of real text are. A vector is one of 64 topic centres plus noise, so
  the vectors cluster as embeddings of real text do. A note is 20 pieces. The GIN and HNSW
  indexes are dropped before the rows are written and built after, timed, as a first import
  would be built by a restore.
  """

  import MishkaCmsCore.Test.Factory, only: [create_site!: 1, create_user_with_permissions!: 2]

  alias MishkaAutomation.Knowledge
  alias MishkaAutomation.Knowledge.{Partitions, Question, Reader, Retriever, Search, Spaces}
  alias MishkaAutomation.Knowledge.Retriever.Meaning
  alias MishkaAutomation.Repo
  alias MishkaAutomation.Test.Factory
  alias MishkaAutomation.Test.Knowledge, as: TestKnowledge

  @syllables ~w(ka lo mi ne su ta ri po ve da lu ze mo fa ni)
  @vocabulary for(a <- @syllables, b <- @syllables, c <- @syllables, do: a <> b <> c)
              |> Enum.take(3000)
  @pieces_table "mishka_automation_knowledge_pieces"
  @vectors_table "mishka_automation_knowledge_vectors"
  @items_table "mishka_automation_knowledge_items"
  @notes_table "mishka_automation_knowledge_notes"
  @memories_table "mishka_automation_knowledge_memories"
  @spaces_table "mishka_automation_knowledge_spaces"
  @gin "mishka_automation_knowledge_pieces_search_index"
  @gin_simple "mishka_automation_knowledge_pieces_search_simple_index"
  @hnsw "mishka_automation_knowledge_vectors_hnsw_384"
  @per_note 20

  @doc "The 3,000 made-up words the text is drawn from, the most common first."
  @spec vocabulary() :: [String.t()]
  def vocabulary, do: @vocabulary

  @doc """
  The test embedder's concepts for a space of 384: 383 words, one concept each, past the hundred
  most common.
  """
  @spec concepts() :: [[String.t()]]
  def concepts, do: @vocabulary |> Enum.slice(100, 383) |> Enum.map(&[&1])

  @doc """
  Fills the database (see the moduledoc). `opts`: `sites` (500), `pieces` (1,000,000), `large`
  (200,000). Answers the searched sites, each `%{site, admin, member, project}` (the member
  only on `:large`), with the times of the writes and the index builds, in milliseconds.
  """
  @spec generate!(keyword()) :: map()
  def generate!(opts \\ []) do
    sites = Keyword.get(opts, :sites, 500)
    total = Keyword.get(opts, :pieces, 1_000_000)
    large = Keyword.get(opts, :large, 200_000)

    searched = %{large: searched!(:large), small: searched!(:small), middle: searched!(:middle)}
    others = sites - 3
    smalls = div(others, 4)
    rest = others - smalls
    each = max(div(total - large - 2_100 - smalls * 100, max(rest, 1)), 1)

    {written, _ok} =
      :timer.tc(fn ->
        sql!("DROP INDEX IF EXISTS #{@gin}")
        sql!("DROP INDEX IF EXISTS #{@gin_simple}")
        sql!("DROP INDEX IF EXISTS #{@hnsw}")

        sql!(
          "CREATE TEMP TABLE scale_plan (site_id uuid, memory_id uuid, project_id uuid, scope text, pieces int, notes boolean)"
        )

        plan_searched!(searched, large)
        background!(searched.large.site.id, smalls, rest, each)
        items!()
        pieces!()
        spaces!()
        vectors!()
        embedded!()
      end)

    {gin, _ok} =
      :timer.tc(fn ->
        sql!(
          "CREATE INDEX #{@gin} ON #{@pieces_table} USING gin (search) WHERE search_config <> 'simple'"
        )

        sql!(
          "CREATE INDEX #{@gin_simple} ON #{@pieces_table} USING gin (search) WHERE search_config = 'simple'"
        )
      end)

    {hnsw, _ok} =
      :timer.tc(fn ->
        sql!("SET maintenance_work_mem = '1GB'")

        sql!(
          "CREATE INDEX #{@hnsw} ON #{@vectors_table} USING hnsw ((embedding::halfvec(384)) halfvec_cosine_ops) WHERE dimensions = 384"
        )

        sql!("RESET maintenance_work_mem")
      end)

    for table <- [@pieces_table, @vectors_table, @items_table, @notes_table, @memories_table],
        do: sql!("ANALYZE #{table}")

    Map.merge(searched, %{
      ms: %{
        written: div(written, 1000),
        gin: div(gin, 1000),
        hnsw: div(hnsw, 1000)
      },
      counts: counts()
    })
  end

  @doc """
  Runs `write` with the HNSW index of 384 dropped and builds the same index after it, as a
  restore does, and answers what `write` does: 10,000 vectors put into the index one by one take
  far longer than the index built once over them. The index's definition is read from the
  catalog, so it is the one the migrations made. For a sync test only: the table stays locked
  until the test's transaction ends.
  """
  @spec indexed_after((-> result)) :: result when result: var
  def indexed_after(write) when is_function(write, 0) do
    definition = hnsw_definition()
    sql!("DROP INDEX #{@hnsw}")
    result = write.()

    # Parallel workers keep all of maintenance_work_mem (64 MB) in shared memory, and a Postgres in
    # Docker has no more than that (its /dev/shm): one process builds the index in its own memory.
    sql!("SET LOCAL max_parallel_maintenance_workers = 0")
    # A partitioned table's index is told as `ON ONLY`, which would leave its partitions without.
    definition |> String.replace(" ON ONLY ", " ON ", global: false) |> sql!()
    ^definition = hnsw_definition()
    result
  end

  @doc """
  Fills the partition of the site `site_id` with `theirs` pieces of one other site, whose vectors
  are all closer to the question answered than any of the site's own, so an index both share gives
  the other site's first: the worst case of a shared index. With `mine:`, the site gets as many
  pieces too, their vectors about 0.3 from the question. Answers the question's vector, for
  `nearest/4`; the caller runs `ANALYZE` when the planner should know the new rows.
  """
  @spec neighbours!(String.t(), keyword()) :: [float()]
  def neighbours!(site_id, opts) do
    if mine = opts[:mine], do: neighbour!(site_id, mine, 0.6)
    neighbour!(beside!(site_id), Keyword.fetch!(opts, :theirs), 0.0)
    List.duplicate(1.0, 384)
  end

  @doc """
  The pieces the meaning arm answers `reader` for the question's `vector` in `space`, at most
  `limit`, with no floor under how close they must be, in a search's own transaction.
  """
  @spec nearest(Reader.t(), map(), [float()], pos_integer()) :: [Ash.Resource.Record.t()]
  def nearest(reader, space, vector, limit) do
    {:ok, _kept} =
      MishkaCmsCore.Settings.put("automation.knowledge.meaning_floor", 0, site_id: reader.site_id)

    base = Search.base(reader, %{memory_ids: reader.memory_ids, widest: :site})
    options = %{limit: limit, reader: reader, space: space, vector: {:ok, vector}, widest: :site}

    {:ok, %{pieces: pieces}} =
      Retriever.planned(reader.site_id, fn ->
        Meaning.retrieve(base, Question.new(question(1)), options)
      end)

    pieces
  end

  # A new site whose rows Postgres keeps in the partition of `site_id`.
  defp beside!(site_id) do
    %{id: id} = create_site!(name: "Beside #{System.unique_integer([:positive])}")
    if place(id) == place(site_id), do: id, else: beside!(site_id)
  end

  defp place(site_id) do
    %{rows: [[place]]} =
      sql!(
        "SELECT at FROM generate_series(0, $1::int - 1) at WHERE satisfies_hash_partition('#{@vectors_table}'::regclass, $1::int, at, $2::uuid)",
        [Partitions.count(), dump(site_id)]
      )

    place
  end

  # `pieces` more pieces of the site in its Site memory, each with a vector in its live space:
  # noise around the question's vector, every other number of it moved by `off`.
  defp neighbour!(site_id, pieces, off) do
    {:ok, memory} = Knowledge.site_memory(site_id)
    space = Spaces.live(site_id) || TestKnowledge.stub_embedder(%{id: site_id}, concepts())

    sql!(
      """
      INSERT INTO #{@items_table}
        (site_id, memory_id, scope, source, state, title, version_number, content_hash,
         pieces_count, indexed_at)
      SELECT $1::uuid, $2::uuid, 'site', 'note', 'fresh', 'Neighbour ' || n, 1, 'neighbour ' || n,
             LEAST(#{@per_note}, $3::int - (n - 1) * #{@per_note}), now() AT TIME ZONE 'utc'
      FROM generate_series(1, ceil($3::int / #{@per_note}.0)::int) n
      """,
      [dump(site_id), dump(memory.id), pieces]
    )

    sql!(
      """
      INSERT INTO #{@pieces_table}
        (site_id, item_id, memory_id, scope, place, text, title, hash, tokens, language,
         search_config)
      SELECT i.site_id, i.id, i.memory_id, i.scope, p, 'Neighbour ' || p, i.title,
             md5(i.id::text || p), 2, 'en', 'english'
      FROM #{@items_table} i, generate_series(1, i.pieces_count::int) p
      WHERE i.site_id = $1::uuid AND i.content_hash LIKE 'neighbour %'
      """,
      [dump(site_id)]
    )

    sql!(
      """
      INSERT INTO #{@vectors_table} (site_id, space_id, piece_id, dimensions, embedding)
      SELECT p.site_id, $2::uuid, p.id, 384,
             (SELECT array_agg(1 + $3::float8 * (1 - 2 * (n % 2)) + random() - 0.5)
              FROM generate_series(1, 384 + 0 * p.place) n)::vector
      FROM #{@pieces_table} p JOIN #{@items_table} i ON i.id = p.item_id
      WHERE p.site_id = $1::uuid AND i.content_hash LIKE 'neighbour %'
      """,
      [dump(site_id), dump(space.id), off]
    )
  end

  defp hnsw_definition do
    %{rows: [[definition]]} =
      Repo.query!("SELECT pg_get_indexdef($1::text::regclass)", [@hnsw])

    definition
  end

  defp searched!(kind) do
    site = create_site!(name: "Scale #{kind} #{System.unique_integer([:positive])}")
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = Factory.create_project!([name: "Scale project 1"], actor: admin, tenant: site.id)

    projects =
      if kind == :large,
        do: [
          project
          | for(
              at <- 2..5,
              do:
                Factory.create_project!([name: "Scale project #{at}"],
                  actor: admin,
                  tenant: site.id
                )
            )
        ],
        else: [project]

    {:ok, _made} = Knowledge.ensure_memories(site.id)
    TestKnowledge.stub_embedder(site, concepts())

    member =
      if kind == :large, do: TestKnowledge.reader(site, project: project, role: :viewer)

    %{site: site, admin: admin, member: member, project: project, projects: projects}
  end

  defp plan_searched!(searched, large) do
    for {kind, %{site: site, projects: projects}} <- searched,
        do: planned!(kind, site.id, memories(site.id), projects, large)
  end

  defp planned!(:large, site_id, memories, projects, large) do
    plan!(site_id, memories.site, nil, "site", div(large * 60, 100))

    for project <- projects,
        do: plan!(site_id, memories[project.id], project.id, "project", div(large * 8, 100))
  end

  defp planned!(:small, site_id, memories, _projects, _large),
    do: plan!(site_id, memories.site, nil, "site", 100)

  defp planned!(:middle, site_id, memories, _projects, _large),
    do: plan!(site_id, memories.site, nil, "site", 2_000)

  defp memories(site_id) do
    MishkaAutomation.KnowledgeMemory
    |> Ash.Query.select([:id, :origin, :project_id])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Map.new(fn
      %{origin: :site, id: id} -> {:site, id}
      %{project_id: project_id, id: id} -> {project_id, id}
    end)
  end

  defp plan!(site_id, memory_id, project_id, scope, pieces) do
    sql!(
      "INSERT INTO scale_plan VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5, true)",
      [dump(site_id), dump(memory_id), project_id && dump(project_id), scope, pieces]
    )
  end

  # The other sites, their Site memories copied from the large site's, and their share of the
  # pieces: `smalls` of 100, `rest` of `each`.
  defp background!(template_site, smalls, rest, each) do
    sql!(
      """
      INSERT INTO sites (name, host)
      SELECT 'Scale site ' || n, 'scale-' || n || '.test' FROM generate_series(1, $1::int) n
      """,
      [smalls + rest]
    )

    sql!(
      """
      INSERT INTO #{@memories_table} (name, kind, origin, system, site_id)
      SELECT t.name, t.kind, t.origin, t.system, s.id
      FROM sites s
      CROSS JOIN (SELECT name, kind, origin, system FROM #{@memories_table}
                  WHERE site_id = $1::uuid AND origin = 'site') t
      WHERE s.host LIKE 'scale-%.test'
      """,
      [dump(template_site)]
    )

    sql!(
      """
      INSERT INTO scale_plan
      SELECT m.site_id, m.id, NULL, 'site',
             CASE WHEN row_number() OVER (ORDER BY m.site_id) <= $1 THEN 100 ELSE $2 END, false
      FROM #{@memories_table} m JOIN sites s ON s.id = m.site_id
      WHERE s.host LIKE 'scale-%.test'
      """,
      [smalls, each]
    )
  end

  # A note of 20 pieces is an item; the searched sites' items have their note, the others' are
  # items of no note (a linked record's shape), which search reads the same way.
  defp items! do
    sql!("""
    CREATE TEMP TABLE scale_items AS
    SELECT p.site_id, p.memory_id, p.project_id, p.scope, n,
           LEAST(#{@per_note}, p.pieces - (n - 1) * #{@per_note}) AS pieces,
           CASE WHEN p.notes THEN uuid_generate_v7() END AS note_id
    FROM scale_plan p, generate_series(1, ceil(p.pieces / #{@per_note}.0)::int) n
    """)

    sql!("""
    INSERT INTO #{@notes_table} (id, title, site_id, memory_id, project_id, scope, version_number)
    SELECT note_id, 'Scale note ' || n, site_id, memory_id, project_id, scope, 1
    FROM scale_items WHERE note_id IS NOT NULL
    """)

    sql!("""
    INSERT INTO #{@items_table}
      (site_id, memory_id, project_id, scope, note_id, source, state, title, version_number,
       content_hash, pieces_count, indexed_at)
    SELECT site_id, memory_id, project_id, scope, note_id, 'note', 'fresh', 'Scale note ' || n, 1,
           md5(site_id::text || n), pieces, now() AT TIME ZONE 'utc'
    FROM scale_items
    """)
  end

  # Every item's pieces, the text drawn in the database; the trigger writes the `tsvector`.
  defp pieces! do
    sql!(
      """
      INSERT INTO #{@pieces_table}
        (site_id, item_id, memory_id, project_id, scope, place, text, title, hash, tokens,
         language, search_config)
      SELECT i.site_id, i.id, i.memory_id, i.project_id, i.scope, p, t.text, i.title,
             md5(i.id::text || p), 78, 'en', 'english'
      FROM #{@items_table} i
      CROSS JOIN LATERAL generate_series(1, i.pieces_count::int) p
      CROSS JOIN LATERAL (
        SELECT string_agg(($1::text[])[floor(power(3000, random()))::int], ' ') AS text
        FROM generate_series(1, 60 + 0 * p)
      ) t
      WHERE i.content_hash IS NOT NULL AND i.state = 'fresh'
        AND i.site_id IN (SELECT site_id FROM scale_plan)
      """,
      [@vocabulary]
    )
  end

  defp spaces! do
    sql!("""
    INSERT INTO #{@spaces_table} (embedder, model, settings, dimensions, state, site_id, live_at)
    SELECT 'test.stub', 'concepts', '{}', 384, 'live', s.site_id, now() AT TIME ZONE 'utc'
    FROM (SELECT DISTINCT site_id FROM scale_plan WHERE NOT notes) s
    """)
  end

  # One of 64 topic centres plus noise for every piece, in its site's live space.
  defp vectors! do
    sql!("""
    CREATE TEMP TABLE scale_centres AS
    SELECT k, (SELECT array_agg((random() - 0.5) * 2) FROM generate_series(1, 384 + 0 * k))::vector AS centre
    FROM generate_series(0, 63) k
    """)

    sql!("""
    INSERT INTO #{@vectors_table} (site_id, space_id, piece_id, dimensions, embedding)
    SELECT p.site_id, s.id, p.id, 384, c.centre + n.noise
    FROM #{@pieces_table} p
    JOIN #{@spaces_table} s ON s.site_id = p.site_id AND s.state = 'live'
    JOIN scale_centres c ON c.k = (hashtext(p.id::text) & 63)
    CROSS JOIN LATERAL (
      SELECT array_agg(random() - 0.5)::vector AS noise FROM generate_series(1, 384 + 0 * p.place)
    ) n
    WHERE p.site_id IN (SELECT site_id FROM scale_plan)
    """)
  end

  # Each space's counts, as its embed job keeps them.
  defp embedded! do
    sql!("""
    UPDATE #{@spaces_table} s SET embedded = v.count, pieces = v.count
    FROM (SELECT space_id, count(*) AS count FROM #{@vectors_table}
          WHERE site_id IN (SELECT site_id FROM scale_plan) GROUP BY space_id) v
    WHERE s.id = v.space_id
    """)
  end

  defp counts do
    %{rows: [[sites, pieces, vectors]]} =
      sql!("""
      SELECT (SELECT count(DISTINCT site_id) FROM scale_plan),
             (SELECT count(*) FROM #{@pieces_table} WHERE site_id IN (SELECT site_id FROM scale_plan)),
             (SELECT count(*) FROM #{@vectors_table} WHERE site_id IN (SELECT site_id FROM scale_plan))
      """)

    %{sites: sites, pieces: pieces, vectors: vectors}
  end

  @doc """
  `times` searches as `actor` after one warm one, each timed by its own span, in microseconds,
  sorted. A question is a common word and one to four rarer ones, as people ask. `opts` go to
  `MishkaAutomation.Knowledge.search/3` (`arms: ["words"]` for words alone).
  """
  @spec timed(map(), pos_integer(), keyword()) :: [non_neg_integer()]
  def timed(actor, times, opts \\ []) do
    {:ok, reader} = Reader.new(actor)
    ref = :telemetry_test.attach_event_handlers(self(), [Search.span_event() ++ [:stop]])
    {:ok, _warm} = Knowledge.search(question(0), reader, opts)

    receive do
      {_stop, ^ref, _measurements, _metadata} -> :ok
    end

    times =
      for at <- 1..times do
        {:ok, _result} = Knowledge.search(question(at), reader, opts)

        receive do
          {_stop, ^ref, %{duration: duration}, _metadata} ->
            System.convert_time_unit(duration, :native, :microsecond)
        end
      end

    :telemetry.detach(ref)
    Enum.sort(times)
  end

  @doc "The `nth` percentile of sorted `times`."
  @spec percentile([number()], 1..100) :: number()
  def percentile(times, nth), do: Enum.at(times, max(ceil(length(times) * nth / 100) - 1, 0))

  @doc "The question of `at`: a common word (past the hundred stop-word stand-ins) and rarer ones."
  @spec question(non_neg_integer()) :: String.t()
  def question(at) do
    :rand.seed(:exsss, {at, 7, 11})
    rarer = for _word <- 1..(1 + rem(at, 4)), do: Enum.at(@vocabulary, 100 + :rand.uniform(1400))
    Enum.join([Enum.at(@vocabulary, 100 + rem(at * 37, 200)) | rarer], " ")
  end

  @doc """
  Each database query one search as `actor` makes, with its time, SQL and parameters, in order:
  `[%{source: table, ms: ms, sql: sql, params: params}]`.
  """
  @spec counted(map(), keyword()) :: [map()]
  def counted(actor, opts \\ []) do
    {:ok, reader} = Reader.new(actor)
    {:ok, _warm} = Knowledge.search(question(0), reader, opts)
    test = self()
    handler = "knowledge-scale-#{inspect(test)}"
    repo = Application.fetch_env!(:mishka_cms_core, :repo)

    :telemetry.attach(
      handler,
      repo.config()[:telemetry_prefix] ++ [:query],
      fn _event, measurements, metadata, _config ->
        if self() == test,
          do:
            send(
              test,
              {:scale_query,
               %{
                 source: metadata[:source],
                 ms:
                   System.convert_time_unit(measurements[:total_time] || 0, :native, :microsecond) /
                     1000,
                 sql: metadata.query,
                 params: metadata.params
               }}
            )
      end,
      nil
    )

    {:ok, _result} = Knowledge.search(question(3), reader, opts)
    :telemetry.detach(handler)
    received([])
  end

  defp received(queries) do
    receive do
      {:scale_query, query} -> received([query | queries])
    after
      0 -> Enum.reverse(queries)
    end
  end

  @doc """
  The plan of each query of `queries` (`counted/2`) that reads the pieces or the vectors, run
  with `EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)` in one transaction with search's own settings
  and `settings` (`[{"enable_seqscan", "off"}]`, so a test of a few rows sees the plan a large
  table gets): `%{sql, ms, blocks, scans}`, `blocks` the
  pages it touched (shared hit and read: the same for the same rows and plan, unlike a time),
  each scan `%{node, relation, index}` of a node that reads a table or an index.
  """
  @spec plans([map()], [{String.t(), String.t()}]) :: [map()]
  def plans(queries, settings \\ []) do
    {:ok, plans} =
      Repo.transaction(
        fn ->
          for {name, value} <- settings,
              do: Repo.query!("SELECT set_config($1, $2, true)", [name, value])

          queries |> Enum.map(&planned/1) |> Enum.reject(&is_nil/1)
        end,
        timeout: :infinity
      )

    plans
  end

  # The search's own settings are set again in the transaction, in their order (the words arm turns
  # nested loops off and on around one query), then each read of the pieces or the vectors is explained.
  defp planned(%{sql: "SELECT" <> _rest = sql, params: params}) do
    cond do
      String.contains?(sql, "set_config(") ->
        Repo.query!(sql, params)
        nil

      String.contains?(sql, [@pieces_table, @vectors_table]) ->
        explained(sql, params)

      true ->
        nil
    end
  end

  defp planned(_other), do: nil

  defp explained(sql, params) do
    %{rows: [[[plan]]]} =
      Repo.query!("EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) " <> sql, params, timeout: :infinity)

    top = plan["Plan"]

    %{
      sql: sql,
      ms: plan["Execution Time"],
      blocks: top["Shared Hit Blocks"] + top["Shared Read Blocks"],
      scans: top |> scans() |> methods()
    }
  end

  # Each scan's index method (`btree`, `gin`, `hnsw`), read from the catalog.
  defp methods(scans) do
    names = for %{index: index} <- scans, is_binary(index), uniq: true, do: index

    %{rows: rows} =
      Repo.query!(
        "SELECT c.relname, a.amname FROM pg_class c JOIN pg_am a ON a.oid = c.relam WHERE c.relname = ANY($1)",
        [names]
      )

    methods = Map.new(rows, fn [name, method] -> {name, method} end)
    Enum.map(scans, &Map.put(&1, :method, methods[&1.index]))
  end

  defp scans(node) do
    own =
      case node do
        %{"Relation Name" => relation} ->
          [%{node: node["Node Type"], relation: relation, index: node["Index Name"]}]

        %{"Index Name" => index} ->
          [%{node: node["Node Type"], relation: nil, index: index}]

        _other ->
          []
      end

    own ++ Enum.flat_map(Map.get(node, "Plans", []), &scans/1)
  end

  defp dump(uuid), do: Ecto.UUID.dump!(uuid)

  defp sql!(statement, params \\ []), do: Repo.query!(statement, params, timeout: :infinity)
end
