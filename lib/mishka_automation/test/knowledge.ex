# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Knowledge do
  @moduledoc """
  Knowledge's rows for a test of Automation, or of an extension that plugs into Knowledge: a
  memory, a note, a person who reads them, the index job run at once (`index!/1`), an
  embedder's space and its jobs (`space!/3`, the test embedder's `stub_embedder/3`, `embed!/1`),
  a model provider of the site to embed or rerank on (`on_provider!/2`),
  a site's reranker (`reranker!/3`, `stub_reranker/2`), a capture and its job (`capture!/4`,
  `serve_page/2`, `resolve/1`), a note's share request and its answer (`share_request/1`,
  `decide_share/4`), and search
  with its assertions (`search/3`, `assert_found/3`, `refute_found/3`, `refute_leaks/2`). Each row goes through its resource's own action
  (`MishkaAutomation.Dev.Generator`), so its policies, the scope's ids and the
  `"knowledge:note:before_save"` plugins all run.

      import MishkaAutomation.Test.Knowledge

      reader = reader(site, project: project, role: :editor)
      memory = memory!(site, kind: :project, project_id: project.id, actor: admin)
      note = note!(memory, title: "Refunds", text: "Refunds within 14 days.", actor: reader)
      index!(site)
      [piece] = pieces(note)

  A row made with an `:actor` is made as that person makes it, their permissions checked; one with
  none is made as a seed makes it, unchecked (a note then needs an actor only for a personal one).
  """

  import MishkaCmsCore.Test.Factory, only: [create_user_with_permissions!: 2]
  require Ash.Query

  alias MishkaAutomation.Dev.Generator

  @doc """
  A memory of `site`, made by an admin (`MishkaAutomation.KnowledgeMemory :create`): shared with
  the site unless `kind: :project` and a `project_id` are given. `opts` are the action's input
  and `:actor`, `:authorize?`.
  """
  @spec memory!(map(), keyword()) :: Ash.Resource.Record.t()
  def memory!(site, opts \\ []) do
    opts
    |> call(site.id)
    |> Generator.knowledge_memory()
    |> Generator.generate()
  end

  @doc """
  A memory of `site` that reads the linked source of `source_key` (`MishkaAutomation.Knowledge.Source`):
  read only, its records searched where they are. `opts` as `memory!/2`'s; the source's plugin
  must be on. The memory makes the node listen to the source's record events for the site; that
  ends with the test.
  """
  @spec linked_memory!(map(), String.t(), keyword()) :: Ash.Resource.Record.t()
  def linked_memory!(site, source_key, opts \\ []) do
    ExUnit.Callbacks.on_exit(fn -> MishkaAutomation.Triggers.Taps.put(site.id, %{}) end)
    memory!(site, Keyword.merge([system: source_key, name: "Linked #{source_key}"], opts))
  end

  @doc """
  Sweeps `site`'s linked memories now (`MishkaAutomation.Knowledge.Follow.sweep/1`): the records
  that are new, changed or gone are marked stale and queued; then runs the index jobs
  (`index!/1`). Answers how many items the sweep marked.
  """
  @spec sweep!(map()) :: non_neg_integer()
  def sweep!(site) do
    marked = MishkaAutomation.Knowledge.Follow.sweep(site.id)
    index!(site)
    marked
  end

  @doc """
  A note kept in `memory` with its first version (`MishkaAutomation.KnowledgeNote :add`). `opts`
  are the action's input (`text`, `title`, `scope` and its ids…) and `:actor`, `:authorize?`. A
  memory of `nil` with `scope: :personal` keeps it in the actor's notebook.
  """
  @spec note!(map() | nil, keyword()) :: Ash.Resource.Record.t()
  def note!(memory, opts \\ [])

  def note!(nil, opts) do
    actor = Keyword.fetch!(opts, :actor)

    opts
    |> Keyword.put_new(:scope, :personal)
    |> call(actor.site_id)
    |> Generator.knowledge_note()
    |> Generator.generate()
  end

  def note!(memory, opts) do
    opts
    |> Keyword.put(:memory_id, memory.id)
    |> call(memory.site_id)
    |> Generator.knowledge_note()
    |> Generator.generate()
  end

  @doc """
  A person of `site` who reads Knowledge: holding `permissions` (`admin:dashboard:automation:knowledge`
  unless named) and, when a `:project` is given, a `:role` in it (`:viewer` unless named).
  """
  @spec reader(map(), keyword()) :: Ash.Resource.Record.t()
  def reader(site, opts \\ []) do
    user =
      opts
      |> Keyword.get(:permissions, ["admin:dashboard:automation:knowledge"])
      |> create_user_with_permissions!(site_id: site.id)

    case Keyword.get(opts, :project) do
      nil ->
        user

      project ->
        [project_id: project.id, user_id: user.id, role: Keyword.get(opts, :role, :viewer)]
        |> Keyword.merge(tenant: site.id, authorize?: false)
        |> Generator.project_member()
        |> Generator.generate()

        user
    end
  end

  @doc """
  Runs every waiting `:index` job (`MishkaAutomation.Knowledge.Index`) of the test, now: those a
  saved note queued and any stale item's. `site_or_item` names what the test waits for (a site,
  an item or a note) and is not a filter: a test's database holds only its own rows. A job that
  raises fails the test. Answers the jobs' counts (`AshOban.Test.schedule_and_run_triggers/2`).
  """
  @spec index!(map()) :: map()
  def index!(_site_or_item) do
    AshOban.Test.schedule_and_run_triggers({MishkaAutomation.KnowledgeItem, :index},
      queue: :knowledge_index,
      with_safety: false
    )
  end

  @doc """
  Starts `site` on the test embedder (`MishkaAutomation.Test.KnowledgeStubEmbedder`) with the
  word lists `concepts` that mean one thing each, as Settings starts a model
  (`MishkaAutomation.KnowledgeSpace :start`): live at once when the site has no space, else
  building beside the live one. `opts`: `model:` (`"concepts"`, or `"concepts.v2"` for a change
  of model) and `delay_ms:` (how long each call to the stub takes, as a slow provider's).
  Answers the space; `embed!/1` embeds what waits.

      stub_embedder(site, [["refund", "money back"], ["shipping", "delivery"]])
      note!(memory, title: "Refunds", text: "Refunds take 14 days.")
      index!(site)
      embed!(site)
      reader |> search("how do I get my money back") |> assert_found(note)

  The stub must be installed (`MishkaAutomation.Test.KnowledgeStubEmbedder`, "Installing it").
  """
  @spec stub_embedder(map(), [[String.t()]], keyword()) :: Ash.Resource.Record.t()
  def stub_embedder(site, concepts, opts \\ []) do
    space!(site, "test.stub",
      model: Keyword.get(opts, :model, "concepts"),
      settings:
        opts
        |> Keyword.take([:delay_ms])
        |> Map.new(fn {key, value} -> {Atom.to_string(key), value} end)
        |> Map.put("concepts", concepts)
    )
  end

  @doc """
  Starts `site` on the installed embedder of `key` (`MishkaAutomation.Knowledge.Embedder`), as
  Settings starts a model (`MishkaAutomation.KnowledgeSpace :start`): live at once when the site
  has no space, else building beside the live one. `opts`: `model:` (the first `models/1` lists
  unless named) and `settings:` (a map with string keys, as the embedder's settings keep them).
  Answers the space; `embed!/1` embeds what waits.

      space!(site, "my_extension.embedder", model: "small-v2")
      index!(site)
      embed!(site)
  """
  @spec space!(map(), String.t(), keyword()) :: Ash.Resource.Record.t()
  def space!(site, key, opts \\ []) do
    settings = Keyword.get(opts, :settings, %{})

    model =
      Keyword.get_lazy(opts, :model, fn ->
        {:ok, embedder} = MishkaAutomation.Knowledge.Embedder.fetch(key)
        {:ok, kept} = MishkaAutomation.Knowledge.Embedder.settings(embedder, settings)
        hd(embedder.models(%{site_id: site.id, settings: kept})).id
      end)

    MishkaAutomation.KnowledgeSpace
    |> Ash.Changeset.for_create(:start, %{embedder: key, model: model, settings: settings},
      tenant: site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  @doc """
  A model provider of `site` with its keys (`MishkaAutomation.ModelProvider`), for the core's
  `req_llm` embedder and reranker, whose settings name it by its slug. `opts`:

    * `:actor` (needed): a person who keeps the site's Automation settings;
    * `:kind` (`"openai"`), `:name`, `:base_url`, `:wire` and `:limits` of the row;
    * `:keys`: the secrets of its keys in order, each `secret` or `{secret, use}` (`:everything`,
      `:attended`, `:unattended` or `:spare`), each kept in a connection of its own; none unless
      given.

  Answers the provider's row.

      openai = on_provider!(site, actor: admin, base_url: "https://93.184.215.10/v1", keys: ["sk-test"])
      space!(site, "req_llm", model: "text-embedding-3-small", settings: %{"provider" => openai.slug})
  """
  @spec on_provider!(map(), keyword()) :: Ash.Resource.Record.t()
  def on_provider!(site, opts) do
    base = [actor: Keyword.fetch!(opts, :actor), tenant: site.id]
    {keys, row} = opts |> Keyword.delete(:actor) |> Keyword.pop(:keys, [])

    provider =
      [kind: "openai"]
      |> Keyword.merge(row)
      |> Keyword.merge(base)
      |> Generator.model_provider()
      |> Generator.generate()

    keys
    |> Enum.with_index()
    |> Enum.each(&provider_key!(&1, provider, base))

    provider
  end

  defp provider_key!({{secret, use}, order}, provider, base) do
    connection =
      [kind: "api_key", secret: secret, base_url: address(provider)]
      |> Keyword.merge(base)
      |> Generator.connection()
      |> Generator.generate()

    [provider_id: provider.id, connection_id: connection.id, use: use, order: order]
    |> Keyword.merge(base)
    |> Generator.model_provider_key()
    |> Generator.generate()
  end

  defp provider_key!({secret, order}, provider, base),
    do: provider_key!({{secret, :everything}, order}, provider, base)

  # A key goes only to the host its connection names, so to the provider's own.
  defp address(%{base_url: nil, kind: kind}) do
    {:ok, plugin} = MishkaAutomation.Plugins.fetch(:model_providers, kind)
    MishkaAutomation.Plugins.values(plugin).base_url
  end

  defp address(%{base_url: url}), do: url

  @doc """
  Turns `site`'s reranker on: the test reranker (`MishkaAutomation.Test.KnowledgeStubReranker`)
  with its model `prefer` and the words whose hits it puts first, as Settings would keep it
  (`MishkaAutomation.Knowledge.Reranker`); `model: "reverse"` answers the fused order
  backwards. Answers `:ok`; `stub_reranker(site, nil)` turns it off.

      stub_reranker(site, prefer: ["fourteen"])
      people.admin |> search("refunds") |> assert_found(fourteen_days, within: 1)

  The stub must be installed (`MishkaAutomation.Test.KnowledgeStubReranker`, "Installing it").
  """
  @spec stub_reranker(map(), keyword() | nil) :: :ok
  def stub_reranker(site, nil), do: reranker!(site, nil)

  def stub_reranker(site, opts) do
    reranker!(site, "test.stub",
      model: Keyword.get(opts, :model, "prefer"),
      settings: %{"prefer" => Keyword.get(opts, :prefer, [])}
    )
  end

  @doc """
  Turns `site`'s reranker on: the installed reranker of `key`
  (`MishkaAutomation.Knowledge.Reranker`) with `opts`' `model:` (the first `models/1` lists
  unless named) and `settings:`, kept as Settings keeps a site's pick. A `key` of `nil` turns it
  off. Answers `:ok`.

      reranker!(site, "my_extension.reranker", model: "rank-v1")
      reader |> search("refunds") |> assert_found(policy, within: 1)
  """
  @spec reranker!(map(), String.t() | nil, keyword()) :: :ok
  def reranker!(site, key, opts \\ [])

  def reranker!(site, nil, _opts), do: put_reranker(site, %{})

  def reranker!(site, key, opts) do
    settings = Keyword.get(opts, :settings, %{})

    model =
      Keyword.get_lazy(opts, :model, fn ->
        {:ok, reranker} = MishkaAutomation.Knowledge.Reranker.fetch(key)
        hd(reranker.models(%{site_id: site.id, settings: settings})).id
      end)

    put_reranker(site, %{"reranker" => key, "model" => model, "settings" => settings})
  end

  @doc """
  Turns `site`'s model for voice notes on (`MishkaAutomation.Knowledge.VoiceModel`): `model` of the
  provider `provider` (`on_provider!/2`), kept as Settings keeps a site's pick, with `opts`'
  `price_minute:` in dollars (a string; not known unless given). A `provider` of `nil` turns it
  off. Answers `:ok`.

      stand_in = MishkaAutomation.Test.AIStandIn.start!([{:transcript, "We ship on Friday.", seconds: 30}])
      openai = on_provider!(site, actor: admin, base_url: stand_in.url <> "/v1", keys: ["sk-test"])
      voice_model!(site, openai, model: "gpt-transcribe", price_minute: "0.0045")
  """
  @spec voice_model!(map(), map() | nil, keyword()) :: :ok
  def voice_model!(site, provider, opts \\ [])

  def voice_model!(site, nil, _opts),
    do: put(MishkaAutomation.Knowledge.VoiceModel.key(), site, %{})

  def voice_model!(site, provider, opts) do
    settings =
      case opts[:price_minute] do
        nil -> %{"provider" => provider.slug}
        price -> %{"provider" => provider.slug, "price_minute" => price}
      end

    put(MishkaAutomation.Knowledge.VoiceModel.key(), site, %{
      "model" => Keyword.get(opts, :model, "gpt-transcribe"),
      "settings" => settings
    })
  end

  @doc """
  The bytes of a recording of `seconds` with no sound in it, a `wav`: what a test uploads or hands
  a parser, whose words the stand-in provider answers.
  """
  @spec recording(pos_integer()) :: binary()
  def recording(seconds) do
    format = <<16::32-little, 1::16-little, 1::16-little, 8000::32-little, 8000::32-little>>
    sound = :binary.copy(<<128>>, seconds * 8000)

    <<"RIFF", 36 + byte_size(sound)::32-little, "WAVEfmt ", format::binary, 1::16-little,
      8::16-little, "data", byte_size(sound)::32-little, sound::binary>>
  end

  @doc """
  A file named `name` (its extension is its format) with `bytes` in it, in `site`'s media library
  and in the place the site keeps its files, for a capture of a file; it is deleted with the test.
  Answers its `MishkaCmsCore.Runtime.Media` row; `fields` are its other fields (`type:`,
  `description:`), made up where none are given.

      file = media_file!(site, "planning.m4a", recording(30))
      capture!("file", %{media_id: file.id}, person)
  """
  @spec media_file!(map(), String.t(), binary(), keyword()) :: Ash.Resource.Record.t()
  # The test kit: the path is the one the core answers for a file the test names.
  # sobelow_skip ["Traversal.FileModule"]
  def media_file!(site, name, bytes, fields \\ []) do
    "." <> format = Path.extname(name)
    relative = "/uploads/#{site.id}/media/#{System.unique_integer([:positive])}-#{name}"
    {:ok, %{active: path}} = MishkaCmsCore.Runtime.Media.storage_paths(relative, site.id)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, bytes)
    ExUnit.Callbacks.on_exit(fn -> File.rm(path) end)

    [
      site_id: site.id,
      name: name,
      format: format,
      size: byte_size(bytes),
      relative_path: relative
    ]
    |> Keyword.merge(fields)
    |> MishkaCmsCore.Test.Factory.create_media!()
  end

  defp put_reranker(site, value), do: put(MishkaAutomation.Knowledge.Reranker.key(), site, value)

  defp put(key, site, value) do
    {:ok, _kept} =
      MishkaCmsCore.Settings.put(key, value, site_id: site.id)

    :ok
  end

  @doc """
  Wakes the embedding spaces of `site` as the hourly sweep does
  (`MishkaAutomation.Knowledge.Embedding.wake/1`) and runs every waiting `:embed` job of the
  test now, with the next batches they queue; a job that raises fails the test. `opts` go to
  `Oban.drain_queue/2` (`with_scheduled: true` runs a job a "slow down" snoozed, or a `:purge`
  queued for later). A batch that a budget holds (`space.batch_held`) queues itself again a
  minute later, so run it with `with_scheduled: true, with_recursion: false` while it is still
  held: with recursion such a drain never ends. Answers the jobs' counts (`Oban.drain_queue/2`).
  """
  @spec embed!(map(), keyword()) :: map()
  def embed!(site, opts \\ []) do
    MishkaAutomation.Knowledge.Embedding.wake(site.id)

    Oban.drain_queue(
      Keyword.merge([queue: :knowledge_embed, with_safety: false, with_recursion: true], opts)
    )
  end

  @doc "The item of `note`, read as the system: `nil` before its first save that made it fresh."
  @spec item(map()) :: Ash.Resource.Record.t() | nil
  def item(note) do
    MishkaAutomation.KnowledgeItem
    |> Ash.Query.filter(note_id == ^note.id)
    |> Ash.read_one!(tenant: note.site_id, authorize?: false)
  end

  @doc "The pieces of `note` (or of an item), in their order, read as the system."
  @spec pieces(map()) :: [Ash.Resource.Record.t()]
  def pieces(%MishkaAutomation.KnowledgeItem{} = item) do
    MishkaAutomation.KnowledgePiece
    |> Ash.Query.filter(item_id == ^item.id)
    |> Ash.Query.sort(place: :asc)
    |> Ash.read!(tenant: item.site_id, authorize?: false)
  end

  def pieces(note) do
    MishkaAutomation.KnowledgePiece
    |> Ash.Query.filter(item.note_id == ^note.id)
    |> Ash.Query.sort(place: :asc)
    |> Ash.read!(tenant: note.site_id, authorize?: false)
  end

  @doc """
  Searches `question` as `reader` (a `MishkaAutomation.Knowledge.Reader`, or a person, read on
  their own site or the one `site_id:` names) through `MishkaAutomation.Knowledge.search/3`, and
  answers its result; a refused search fails the test.

      people.admin |> search("refunds") |> assert_found(note) |> refute_found(draft)
  """
  @spec search(map(), String.t(), keyword()) :: map()
  def search(reader, question, opts \\ []) do
    reader = as_reader(reader, opts)

    case MishkaAutomation.Knowledge.search(question, reader, opts) do
      {:ok, result} -> Map.put(result, :reader, reader)
      {:error, sentence} -> ExUnit.Assertions.flunk("the search was refused: " <> sentence)
    end
  end

  defp as_reader(%MishkaAutomation.Knowledge.Reader{} = reader, _opts), do: reader

  defp as_reader(actor, opts) do
    case MishkaAutomation.Knowledge.Reader.new(actor, Keyword.take(opts, [:site_id, :caller])) do
      {:ok, reader} -> reader
      {:error, sentence} -> ExUnit.Assertions.flunk("the reader was refused: " <> sentence)
    end
  end

  @doc """
  Asserts `result` holds a hit of `row` (a note, an item, or a linked record with its `id`), at
  most `within:` places from the top when given, and answers `result`.
  """
  @spec assert_found(map(), map(), keyword()) :: map()
  def assert_found(result, row, opts \\ []) do
    place = Enum.find_index(result.hits, &hit_of?(&1, row))

    ExUnit.Assertions.assert(
      place != nil,
      "#{describe(row)} is not among the #{length(result.hits)} hits"
    )

    if within = opts[:within],
      do:
        ExUnit.Assertions.assert(
          place < within,
          "#{describe(row)} is hit #{place + 1}, not within #{within}"
        )

    result
  end

  @doc "Asserts `result` holds no hit of `row`, and answers `result`."
  @spec refute_found(map(), map(), keyword()) :: map()
  def refute_found(result, row, _opts \\ []) do
    ExUnit.Assertions.refute(
      Enum.any?(result.hits, &hit_of?(&1, row)),
      "#{describe(row)} was found"
    )

    result
  end

  @doc """
  Asserts every hit of `result` (made by `search/3`, which names its site) is a note `reader`
  reads through `MishkaAutomation.KnowledgeNote` itself (its own policies, its own read), or a
  linked record its source's read action answers as that reader, so search never answers more
  than the records' own rules let the reader see. Answers `result`.
  """
  @spec refute_leaks(map(), map()) :: map()
  def refute_leaks(result, reader) do
    {actor, site_id} = actor(Map.get(result, :reader) || reader)
    ids = for %{note_id: id} <- result.hits, is_binary(id), uniq: true, do: id

    readable =
      MishkaAutomation.KnowledgeNote
      |> Ash.Query.filter(id in ^ids)
      |> Ash.read!(actor: actor, tenant: site_id)
      |> MapSet.new(& &1.id)

    for id <- ids,
        do:
          ExUnit.Assertions.assert(
            MapSet.member?(readable, id),
            "a hit of note #{id} is not readable by its reader"
          )

    linked = Enum.filter(result.hits, &is_binary(&1[:record_id]))

    {_allowed, refused} =
      MishkaAutomation.Knowledge.Source.allowed(
        linked,
        as_reader(Map.get(result, :reader) || reader, site_id: site_id)
      )

    for hit <- refused,
        do:
          ExUnit.Assertions.flunk(
            "a hit of record #{hit.record_id} is not readable by its reader"
          )

    result
  end

  @doc """
  Captures `input` through the capturing source `source_key` as `actor`
  (`MishkaAutomation.Knowledge.Capture.start/4`, with `opts`) and runs its job and the index jobs
  it queues at once. Answers the capture as its job left it; a capture refused answers
  `{:error, sentence}`.

      serve_page("<h1>Refunds</h1><p>They take 14 days.</p>")
      capture = capture!("link", %{url: "https://docs.example.com/refunds"}, admin)
      assert capture.state == :asking
  """
  @spec capture!(String.t(), map(), map(), keyword()) ::
          MishkaAutomation.KnowledgeCapture.t() | {:error, String.t()}
  def capture!(source_key, input, actor, opts \\ []) do
    case MishkaAutomation.Knowledge.Capture.start(source_key, input, actor, opts) do
      {:ok, capture} ->
        run_captures!()

        Ash.get!(MishkaAutomation.KnowledgeCapture, capture.id,
          tenant: capture.site_id,
          authorize?: false
        )

      {:error, sentence} ->
        {:error, sentence}
    end
  end

  @doc """
  Runs every waiting capture job (`MishkaAutomation.KnowledgeCapture :run`) of the test now, and the
  index jobs they queue (both on `knowledge_index`).
  """
  @spec run_captures!() :: map()
  def run_captures! do
    AshOban.Test.schedule_and_run_triggers({MishkaAutomation.KnowledgeCapture, :run},
      queue: :knowledge_index,
      with_safety: false
    )
  end

  @doc """
  Answers every link a capture fetches in this test with `body` (`200`, `content_type`
  `text/html` unless named), or with what `fun` answers for the `Plug.Conn` when a function is
  given. The stub is the test process's own (`Req.Test`), so tests run side by side.
  """
  @spec serve_page(String.t() | (Plug.Conn.t() -> Plug.Conn.t()), String.t()) :: :ok
  def serve_page(body_or_fun, content_type \\ "text/html")

  def serve_page(fun, _content_type) when is_function(fun, 1),
    do: Req.Test.stub(MishkaAutomation.Knowledge.Source.Link, fun)

  # The test kit: a `Req.Test` stub serves the page the test wrote; no browser reads it.
  # sobelow_skip ["XSS.ContentType", "XSS.SendResp"]
  def serve_page(body, content_type) do
    Req.Test.stub(MishkaAutomation.Knowledge.Source.Link, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type(content_type)
      |> Plug.Conn.send_resp(200, body)
    end)
  end

  @doc """
  Answers every address a source or a capture fetches in this test from `pages`, keyed by the
  request's path (`"/robots.txt"`, `"/docs/refunds"`, `"/feed.xml"`): a body is a `200` HTML page,
  `{content_type, body}` names its type, a status alone (`404`, `500`) is answered empty, and
  `:no_connection` or `:no_answer` is a request nobody answers. A path not in `pages` is a `404`. Each request is also sent to the test process as
  `{:served, path}`, so a test asserts which pages were read, and which never were.

      serve_site(%{
        "/robots.txt" => {"text/plain", "User-agent: *\\nDisallow: /private"},
        "/docs" => ~s(<h1>Docs</h1><a href="/docs/refunds">Refunds</a>)
      })
  """
  @spec serve_site(%{
          String.t() =>
            String.t() | {String.t(), String.t()} | pos_integer() | :no_connection | :no_answer
        }) :: :ok
  # The test kit: a `Req.Test` stub serves the pages the test wrote; no browser reads them.
  # sobelow_skip ["XSS.ContentType", "XSS.SendResp"]
  def serve_site(pages) do
    test = self()

    Req.Test.stub(MishkaAutomation.Knowledge.Source.Link, fn conn ->
      send(test, {:served, conn.request_path})

      case Map.get(pages, conn.request_path, 404) do
        status when is_integer(status) ->
          Plug.Conn.send_resp(conn, status, "")

        :no_connection ->
          Req.Test.transport_error(conn, :econnrefused)

        :no_answer ->
          Req.Test.transport_error(conn, :timeout)

        {type, body} ->
          conn |> Plug.Conn.put_resp_content_type(type) |> Plug.Conn.send_resp(200, body)

        body ->
          conn |> Plug.Conn.put_resp_content_type("text/html") |> Plug.Conn.send_resp(200, body)
      end
    end)
  end

  @doc """
  A source that captures by itself (`MishkaAutomation.KnowledgeSource :add`) of `actor`'s site,
  putting its notes in `memory`: `opts` are the action's input (`kind`, `address`, `cap`,
  `depth`, `folder_id`…), a feed of `https://docs.example.com/feed.xml` unless named.
  """
  @spec source!(map(), map(), keyword()) :: MishkaAutomation.KnowledgeSource.t()
  def source!(memory, actor, opts \\ []) do
    input =
      [kind: "feed", address: "https://docs.example.com/feed.xml"]
      |> Keyword.merge(opts)
      |> Map.new()
      |> Map.put(:memory_id, memory.id)

    MishkaAutomation.KnowledgeSource
    |> Ash.Changeset.for_create(:add, input, actor: actor, tenant: memory.site_id)
    |> Ash.create!()
  end

  @doc """
  Runs `source` once now (`MishkaAutomation.Knowledge.Sources.run/2`, `opts` as its own, `now:` the
  clock), then the capture and index jobs it queued. Answers the source as the run left it.
  """
  @spec run_source!(MishkaAutomation.KnowledgeSource.t(), keyword()) ::
          MishkaAutomation.KnowledgeSource.t()
  def run_source!(source, opts \\ []) do
    ran = MishkaAutomation.Knowledge.Sources.run(source, opts)
    run_captures!()
    ran
  end

  @doc """
  Runs every source whose time has come (`MishkaAutomation.KnowledgeSource :run`, on
  `knowledge_capture`), then the capture and index jobs they queued.
  """
  @spec run_sources!() :: map()
  def run_sources! do
    ran =
      AshOban.Test.schedule_and_run_triggers({MishkaAutomation.KnowledgeSource, :run},
        queue: :knowledge_capture,
        with_safety: false
      )

    run_captures!()
    ran
  end

  @doc """
  Runs every cleaning of a memory that was asked for, and its undoing (`MishkaAutomation.KnowledgeMemory :tidy`, on
  `knowledge_capture`).
  """
  @spec tidy_memories!() :: map()
  def tidy_memories! do
    AshOban.Test.schedule_and_run_triggers({MishkaAutomation.KnowledgeMemory, :tidy},
      queue: :knowledge_capture,
      with_safety: false
    )
  end

  @doc """
  The suite's resolver for a captured link's host (`config/test.exs`): a host that starts with
  `inside.` answers a private address, as a name of the server's own network would, every other
  host a public one. No test looks a name up.
  """
  @spec resolve(String.t()) :: {:ok, [:inet.ip_address()]}
  def resolve("inside." <> _rest), do: {:ok, [{10, 0, 0, 7}]}
  def resolve(_host), do: {:ok, [{93, 184, 215, 14}]}

  @doc """
  The open share request of `note` (#235), or nil: what a note that waits narrow asks for.
  """
  @spec share_request(map()) :: Ash.Resource.Record.t() | nil
  def share_request(note) do
    MishkaAutomation.KnowledgeShareRequest
    |> Ash.Query.filter(note_id == ^note.id and state == :open)
    |> Ash.read_one!(tenant: note.site_id, authorize?: false)
  end

  @doc """
  Answers the share `request` as `actor` through its card, as the Knowledge page and Decisions
  do (`MishkaAutomation.Knowledge.ShareForms.answer/3`): `answer` is `"approved"` or `"rejected"`,
  `opts` its `to:` (a scope's name), `again:` and `note:`. Answers the request after.
  """
  @spec decide_share(map(), String.t(), map(), keyword()) :: {:ok, map()} | {:error, term()}
  def decide_share(request, answer, actor, opts \\ []) do
    given =
      %{"answer" => answer, "to" => opts[:to], "again" => opts[:again], "note" => opts[:note]}
      |> Map.reject(fn {_key, value} -> is_nil(value) end)

    MishkaAutomation.Knowledge.ShareForms.answer(request, given, actor)
  end

  defp hit_of?(hit, %MishkaAutomation.KnowledgeItem{id: id}), do: hit.item_id == id
  defp hit_of?(hit, %MishkaAutomation.KnowledgeNote{id: id}), do: hit.note_id == id

  defp hit_of?(hit, %{id: id}),
    do: hit.note_id == id or hit.item_id == id or hit.cite[:record_id] == id

  defp describe(%{title: title}) when is_binary(title), do: inspect(title)
  defp describe(%{id: id}), do: id

  defp actor(%MishkaAutomation.Knowledge.Reader{actor: actor, site_id: site_id}),
    do: {actor, site_id}

  defp actor(actor), do: {actor, actor.site_id}

  defp call(opts, site_id) do
    opts
    |> Keyword.put_new(:tenant, site_id)
    |> Keyword.put_new(:authorize?, Keyword.has_key?(opts, :actor))
  end
end
