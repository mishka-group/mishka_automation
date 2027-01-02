# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source do
  @moduledoc """
  Where Knowledge's text comes from (`docs/knowledge.md`, "Sources"). A linked source names an
  extension's Ash resource and its read action: its records stay the truth, Knowledge keeps only
  a search index of them, and a memory whose system is the source's key is read only. The
  developer writes no search, no chunking and no call to a model.

  A source is one module, or one plain map for a package that must not depend on Automation;
  both are added on `"knowledge:sources"`, whose data is `%{modules: [...], maps: [...]}`:

      defmodule MyDocs.Knowledge do
        use MishkaInstaller.Event.Hook, event: "knowledge:sources", initial: %{priority: 50}

        @impl true
        def call(%{maps: maps} = data) do
          pages = %{
            key: "my_docs.pages",
            label: "My Docs",
            summary: "Published pages, read only",
            mode: :linked,
            resource: MyDocs.Page,
            read: :public_list,
            title: :title,
            text: [:body],
            format: :markdown,
            url: {MyDocs.Paths, :page, []},
            reach: {MyDocs.Paths, :reach, []}
          }

          {:reply, %{data | maps: maps ++ [pages]}}
        end
      end

  The same facts as a module are `use MishkaAutomation.Knowledge.Source, key: ..., ...`, with
  `url/2` and `reach/1` as functions instead of `{module, function, args}`.

    * `resource` and `read`: the Ash read action of the published records. It is run twice:
      by the system to index (`authorize?: false`, so a record that read leaves out, a draft, is
      never indexed), and as the reader at search time, on the best candidates, so a record the
      reader may not read is never answered (`MishkaAutomation.Knowledge.Search`);
    * `title` and `text`: the attribute the title is read from, and the attributes or
      calculations the text is (a page's words drawn from its template, say), joined by a blank
      line, written in `format` (`:markdown`, `:html` or `:text`); a calculation is loaded with
      the record it is read from;
    * `url`: where a person opens a record, `{module, function, args}` called with the record and
      the site's id first;
    * `reach`: the reach tags of a record (`"public"`, `"permission:<name>"`, `"user:<id>"`), a
      list, `{:locks, field}` when the record carries a CMS lock (an attribute or a calculation
      holding a list of permission names, such as the lock a page inherits, read the way the CMS
      opens a locked page, `lock_reach/1`), or `{module, function, args}` called with the record
      first. They filter before
      ranking against the reader's tags (`MishkaAutomation.Knowledge.Reader`); a tag that is out
      of date costs a refill, never a leak, since the read as the reader has the last word;
    * `updated`: the attribute that says when a record last changed (`:updated_at`, by default),
      what the sweep reads the changed records by (`MishkaAutomation.Knowledge.Follow`, "The
      sweep"); give it an index beside the site's. `nil` when the resource does not say: every
      sweep then reads all its records, and the memory form says so;
    * `full_sweep_hours`: how far apart the sweep reads every record (24, by default), to find the
      ones deleted with no event or no longer answered by the read; a source whose records can
      leave the read with no write of their own (another version made the shown one) gives a
      shorter one.

  A map that does not build, or names a resource or a field that is not there, is dropped with
  `[:mishka_cms, :automation_knowledge, :plugin, :dropped]` (`what: :source`) and its reason.
  The test kit is `MishkaAutomation.Test.KnowledgeSourceCase`.

  ## A capturing source

  `mode: :capture` (#237) keeps once what it fetches as a note: a module with `fetch/2`, and
  `check/1` when its input can be refused before anything is fetched, with the `kind` of note it
  makes. Automation's own are `text`, `link`, `file` and `chat_message`; a capture runs through
  `MishkaAutomation.Knowledge.Capture.start/4`, whatever calls it (the Knowledge page, a bot,
  later the AI step):

      defmodule MyExtension.Knowledge.Ticket do
        use MishkaAutomation.Knowledge.Source,
          key: "my_extension.ticket",
          label: "A help desk ticket",
          summary: "Keeps one ticket by its number.",
          mode: :capture,
          kind: :chat

        @impl true
        def check(%{number: number}) when is_integer(number), do: :ok
        def check(_input), do: {:error, "Name the ticket's number."}

        @impl true
        def fetch(%{number: number}, context) do
          with {:ok, ticket} <- MyExtension.Tickets.read(number, context.actor),
               do: {:ok, %{title: ticket.subject, text: ticket.body, format: :markdown}}
        end
      end

  The input reaches `check/1` and `fetch/2` with atom keys, holding only the common keys
  (`url`, `text`, `media_id`, `from`, `title`, `number`) and the ones the source names in
  `inputs: [:slug]`, so a capture never makes an atom from what a caller sent.

  What a capturing source fetches counts as written by somebody outside the site, and its note says so
  (`from_outside`), unless the source says `words: :ours`, as a pasted text and a file of the media library do. The
  records of a linked source are the site's own, which its people published. A run that reads such a note treats it as
  any other words from outside (`MishkaAutomation.Guard.Words`).

  `fetch/2` is handed the input and `%{actor:, site_id:}`, and answers `%{title:, text:}` with
  `format` (`:markdown`, `:html`, `:text`, or a `media_type` for bytes a parser reads, such as
  `"application/pdf"`), and may add `source` (the line the note says it came from) and `tags`.

  ## A source that captures by itself

  A capturing source with `entries/2` (#238) is offered in Knowledge's "Add a source", and a
  `MishkaAutomation.KnowledgeSource` of it runs on its schedule (`MishkaAutomation.Knowledge.Sources`):
  `entries/2` is handed the row and `%{actor:, site_id:}` and answers what it finds, each entry
  with a `key` that stays the same between runs, a `hash` of its text, the capturing source that
  keeps it (`source`, often its own key) and that source's `input`. A new key becomes a capture, a
  changed hash a new version of its note, and with `complete: true` a key no longer found is
  marked gone. `check_source/1` looks at the row's settings before it is kept. An entry that holds the words of a
  person of a chat names them with `writer`, `MishkaAutomation.Knowledge.Source.ChatRoom.writer/2`, so that "Forget me"
  finds it. Automation's own are `crawl`, `feed`, `folder` and `chat_room`:

      @impl true
      def check_source(%{address: "https://" <> _rest}), do: :ok
      def check_source(_source), do: {:error, "An address starts with https://."}

      @impl true
      def entries(%{address: address}, context) do
        with {:ok, tickets} <- MyExtension.Tickets.since_last_week(address, context.actor) do
          entries =
            Enum.map(tickets, fn ticket ->
              %{
                key: ticket.number |> Integer.to_string(),
                title: ticket.subject,
                hash: ticket.updated_at |> DateTime.to_iso8601(),
                source: "my_extension.ticket",
                input: %{number: ticket.number}
              }
            end)

          {:ok, %{entries: entries, complete: true}}
        end
      end
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  require Ash.Query

  alias Ash.Resource.Info
  alias MishkaAutomation.Knowledge.{Parser, Reader}
  alias MishkaAutomation.Plugins

  @formats %{markdown: "text/markdown", html: "text/html", text: "text/plain"}
  @refused [:mishka_cms, :automation_knowledge, :hit, :refused]

  guardedstruct do
    field :mode, atom(),
      default: :linked,
      derives: "validate(enum=Atom[linked::capture])",
      doc:
        "`:linked` follows an extension's records; `:capture` keeps once what it fetches as a note."

    field :resource, module(),
      derives: "validate(atom)",
      doc: "A linked source's Ash resource of the records."

    field :read, atom(),
      derives: "validate(atom)",
      doc:
        "A linked source's read action of the published records, run by the system and as the reader."

    field :title, atom(), derives: "validate(atom)"

    field :text, list(atom()),
      derives: "validate(list, not_empty)",
      doc:
        "A linked source's attributes or calculations the text is read from, joined by a blank line."

    field :format, atom(),
      default: :markdown,
      derives: "validate(enum=Atom[markdown::html::text])"

    field :url, tuple(),
      doc: "`{module, function, args}`, called with the record and the site's id."

    field :reach, any(),
      default: ["public"],
      doc:
        "A list of reach tags, `{:locks, attribute}` for a CMS lock, or `{module, function, args}` called with the record."

    field :updated, atom(),
      default: :updated_at,
      derives: "validate(atom)",
      doc:
        "When a record last changed, what the sweep reads the changed records by; nil when the resource does not say, and every sweep reads all its records."

    field :full_sweep_hours, integer(),
      default: 24,
      derives: "validate(integer, min_len=1, max_len=8760)",
      doc:
        "How many hours apart the sweep reads every record, to find the ones deleted or no longer published; between two, it reads only the records whose `updated` moved."

    field :inputs, list(atom()),
      default: [],
      derives: "validate(list)",
      doc:
        "A capturing source's own input keys, beside the common `url`, `text`, `media_id`, `from`, `title` and `number`."

    field :kind, atom(),
      default: :article,
      derives: "validate(enum=Atom[article::chat::file::web_page])",
      doc: "The kind of the note a capturing source makes (`MishkaAutomation.KnowledgeNote`)."

    field :words, atom(),
      default: :outside,
      derives: "validate(enum=Atom[outside::ours])",
      doc:
        "Whose words a capturing source brings: `:ours` when the site's own people wrote or chose them."

    field :clean, boolean(),
      default: true,
      derives: "validate(boolean)",
      doc:
        "Whether what a capturing source finds goes through the cleaners (`MishkaAutomation.Knowledge.Cleaner`): off for words a person wrote or picked themselves."

    callback :url, [record :: struct(), site_id :: String.t()], String.t() | nil,
      doc: "Where a person opens `record`, instead of the `url` option.",
      optional: true

    callback :reach, [record :: struct()], [String.t()],
      doc: "The reach tags of `record`, instead of the `reach` option.",
      optional: true

    callback :check, [input :: map()], :ok | {:error, String.t()},
      doc:
        "A capturing source's quick look at what a person gave, before anything is fetched: the sentence they read when it is not right.",
      optional: true

    callback :fetch, [input :: map(), context :: map()], {:ok, map()} | {:error, String.t()},
      doc:
        "A capturing source's one read of what it keeps, as `context.actor` on `context.site_id`: `%{title:, text:, format:}` or `%{title:, text:, media_type:}` for bytes such as a PDF, with `source:` and `tags:` when it knows them.",
      optional: true

    callback :check_source, [source :: struct()], :ok | {:error, String.t()},
      doc:
        "A source that captures by itself: its quick look at the `MishkaAutomation.KnowledgeSource` a person is adding (its address, its folder), before anything is fetched.",
      optional: true

    callback :entries,
             [source :: struct(), context :: map()],
             {:ok, map()} | {:error, String.t()} | {:away, String.t()},
             doc:
               "A source that captures by itself: what it finds on one run of the `MishkaAutomation.KnowledgeSource` row, as `context.actor` on `context.site_id`: `%{entries: [%{key:, title:, hash:, source:, input:}], complete: boolean}`, and `failed` and `refused` counts, and in `left_out` the pages not worth keeping, each `%{key:, title:, why:}` (`MishkaAutomation.Knowledge.Worth`). `{:away, sentence}` when nobody answers now: it is run again after some minutes.",
             optional: true
  end

  @typedoc "A source, from a module or a map, with the module that declared it (nil for a map)."
  @type source :: %{required(:source) => t(), required(:module) => module() | nil}

  @doc "The telemetry event of a hit its source's read refused the reader."
  @spec refused_event() :: [atom()]
  def refused_event, do: @refused

  @doc "The event sources are added on."
  @spec event() :: String.t()
  def event, do: MishkaAutomation.Events.knowledge_sources()

  @doc """
  Every source, after the plugins of `"knowledge:sources"` had their say: the modules first, then
  the maps, one per key; a map or a module that does not meet the contract is dropped and told.
  """
  @spec all() :: [source()]
  def all do
    {modules, reply} = Plugins.answer(:knowledge_sources, %{maps: []})

    declared =
      Enum.map(modules, &{Plugins.values(&1), &1}) ++
        Enum.map(maps(reply), &{&1, nil})

    declared
    |> Enum.flat_map(fn {facts, module} -> checked(facts, module) end)
    |> Enum.uniq_by(& &1.source.key)
  end

  defp maps(%{maps: maps}) when is_list(maps), do: maps
  defp maps(_reply), do: []

  @doc "The linked sources only: what a memory's system may be besides the built-in one."
  @spec linked() :: [source()]
  def linked, do: Enum.filter(all(), &(&1.source.mode == :linked))

  @doc "The capturing sources only: a link, a text, a file, a chat message, and the plugins' own."
  @spec capturing() :: [source()]
  def capturing, do: Enum.filter(all(), &(&1.source.mode == :capture))

  @doc """
  The capturing sources that capture by themselves: those with `entries/2`, which a
  `MishkaAutomation.KnowledgeSource` runs on its schedule (`crawl`, `feed`, `folder` and the
  plugins' own).
  """
  @spec running() :: [source()]
  def running,
    do:
      Enum.filter(
        capturing(),
        &(is_atom(&1.module) and function_exported?(&1.module, :entries, 2))
      )

  @doc "The source of `key`, or `:error` when no plugin answers it."
  @spec fetch(String.t()) :: {:ok, source()} | :error
  def fetch(key) when is_binary(key) do
    case Enum.find(all(), &(&1.source.key == key)) do
      nil -> :error
      source -> {:ok, source}
    end
  end

  def fetch(_key), do: :error

  defp among(key, nil), do: fetch(key)

  defp among(key, sources) do
    case Enum.find(sources, &(&1.source.key == key)) do
      nil -> :error
      source -> {:ok, source}
    end
  end

  @doc """
  Checks `facts`, a module's values or a map, against the contract and the resource it names:
  `{:ok, source}`, or `{:error, reason}`, the reason a developer reads.
  """
  @spec check(map(), module() | nil) :: {:ok, source()} | {:error, String.t()}
  def check(%__MODULE__{} = source, module), do: resource_checked(source, module)

  def check(facts, module) when is_map(facts) do
    case builder(facts) do
      {:ok, source} -> resource_checked(source, module)
      {:error, errors} -> {:error, "It does not build: #{inspect(errors)}"}
    end
  end

  def check(_facts, _module), do: {:error, "A source is a map or a module."}

  defp checked(facts, module) do
    case check(facts, module) do
      {:ok, source} ->
        [source]

      {:error, reason} ->
        :telemetry.execute(Parser.dropped_event(), %{count: 1}, %{
          module: module,
          what: :source,
          key: facts |> Map.new() |> Map.get(:key),
          reason: reason
        })

        []
    end
  end

  defp resource_checked(%{mode: :capture}, nil),
    do: {:error, "A capturing source is a module with fetch/2, not a map."}

  defp resource_checked(%{mode: :capture} = source, module) do
    case function_exported?(module, :fetch, 2) do
      true -> {:ok, %{source: source, module: module}}
      false -> {:error, "#{inspect(module)} captures but has no fetch/2."}
    end
  end

  defp resource_checked(source, module) do
    with :ok <- linked_facts(source),
         :ok <- resource(source.resource),
         :ok <- read_action(source),
         :ok <- fields(source, [source.title]),
         :ok <- text_fields(source),
         :ok <- updated(source),
         :ok <- mfa(source.url, :url),
         :ok <- reach_shape(source.reach, source) do
      {:ok, %{source: source, module: module}}
    end
  end

  defp linked_facts(source) do
    case Enum.filter([:resource, :read, :title, :text], &is_nil(Map.get(source, &1))) do
      [] -> :ok
      missing -> {:error, "A linked source names #{Enum.map_join(missing, ", ", &inspect/1)}."}
    end
  end

  defp resource(resource) do
    case Code.ensure_loaded?(resource) and Info.resource?(resource) do
      true -> :ok
      false -> {:error, "#{inspect(resource)} is not an Ash resource."}
    end
  end

  defp read_action(%{resource: resource, read: read}) do
    case Info.action(resource, read) do
      %{type: :read} -> :ok
      _other -> {:error, "#{inspect(resource)} has no read action #{inspect(read)}."}
    end
  end

  defp fields(%{resource: resource}, names) do
    case Enum.reject(names, &Info.attribute(resource, &1)) do
      [] -> :ok
      missing -> {:error, "#{inspect(resource)} has no attribute #{inspect(missing)}."}
    end
  end

  defp text_fields(%{resource: resource, text: names}) do
    case Enum.reject(names, &(Info.attribute(resource, &1) || Info.calculation(resource, &1))) do
      [] ->
        :ok

      missing ->
        {:error, "#{inspect(resource)} has no attribute or calculation #{inspect(missing)}."}
    end
  end

  defp updated(%{updated: nil}), do: :ok
  defp updated(source), do: fields(source, [source.updated])

  defp mfa(nil, _what), do: :ok

  defp mfa({module, function, args}, _what)
       when is_atom(module) and is_atom(function) and is_list(args),
       do: :ok

  defp mfa(_other, what), do: {:error, "#{what} is {module, function, args}."}

  defp reach_shape({:locks, field}, %{resource: resource}) when is_atom(field) do
    case Info.attribute(resource, field) || Info.calculation(resource, field) do
      nil -> {:error, "#{inspect(resource)} has no attribute or calculation #{inspect(field)}."}
      _lock -> :ok
    end
  end

  defp reach_shape(reach, _source) when is_list(reach) do
    case Enum.all?(reach, &is_binary/1) do
      true -> :ok
      false -> {:error, "reach is a list of texts."}
    end
  end

  defp reach_shape(reach, _source), do: mfa(reach, :reach)

  @doc "The media type a source's text is parsed as (`MishkaAutomation.Knowledge.Parser`)."
  @spec media_type(t()) :: String.t()
  def media_type(%__MODULE__{format: format}), do: Map.fetch!(@formats, format)

  @doc """
  The record of `id` on `site_id`, read by the system through the source's read action, so a
  record that read leaves out (a draft) answers `:gone`. A lock or a text field that is a
  calculation is loaded with it. One query.
  """
  @spec record(source(), String.t(), String.t()) :: {:ok, struct()} | :gone
  def record(%{source: source}, site_id, id) do
    source.resource
    |> Ash.Query.for_read(source.read, %{}, tenant: site_id, authorize?: false)
    |> Ash.Query.do_filter(id: id)
    |> Ash.Query.load(lock_load(source) ++ text_load(source))
    |> Ash.read_one()
    |> case do
      {:ok, %{} = record} -> {:ok, record}
      _none -> :gone
    end
  end

  @doc "The title and the text of `record`, the text's fields joined by a blank line."
  @spec text(source(), struct()) :: %{title: String.t() | nil, text: String.t()}
  def text(%{source: source}, record) do
    %{
      title: text_or_nil(Map.get(record, source.title)),
      text:
        source.text
        |> Enum.map(&Map.get(record, &1))
        |> Enum.filter(&(is_binary(&1) and &1 != ""))
        |> Enum.join("\n\n")
    }
  end

  @doc "Where a person opens `record` of `site_id`, or nil."
  @spec url(source(), struct(), String.t()) :: String.t() | nil
  def url(%{module: module} = source, record, site_id) do
    case module && function_exported?(module, :url, 2) do
      true -> module.url(record, site_id)
      _no -> called(source.source.url, [record, site_id])
    end
    |> text_or_nil()
  end

  @doc """
  The reach tags of `record`: `[\"public\"]` unless the source says. A source that gives a record
  no tag (none at all, none that is a text, or a lock only `admin:api:…` names) gives it
  `[\"nobody\"]`, a tag no reader holds: search reads a piece with no tag as a note's, open to its
  memory's readers, so a record with none would reach everyone before ranking.
  """
  @spec reach(source(), struct()) :: [String.t()]
  def reach(%{module: module} = source, record) do
    case module && function_exported?(module, :reach, 1) do
      true -> module.reach(record)
      _no -> reach_of(source.source.reach, record)
    end
    |> List.wrap()
    |> Enum.filter(&is_binary/1)
    |> Enum.uniq()
    |> case do
      [] -> ["nobody"]
      tags -> tags
    end
  end

  defp reach_of(reach, _record) when is_list(reach), do: reach

  defp reach_of({:locks, field}, record),
    do: record |> Map.get(field) |> List.wrap() |> lock_reach()

  defp reach_of(mfa, record), do: called(mfa, [record])

  @doc """
  The reach tags of a CMS lock, a record's list of permission names (`MishkaCmsCore.Accounts.Checks.AccessPermissions`):
  `["public"]` for no lock, otherwise `"permission:<held>"` for every name a reader may hold that
  covers one of them, wildcards included, so a reader holding `members:*` or `*` meets a page
  locked to `members:read` before ranking. A name `admin:api:…` opens for nobody and gives none.

      Source.lock_reach(["members:read"])
      #=> ["permission:members:read", "permission:members:*", "permission:*:read",
      #    "permission:*:*", "permission:*"]
  """
  @spec lock_reach([String.t()]) :: [String.t()]
  def lock_reach([]), do: ["public"]

  def lock_reach(names) do
    for name <- names,
        is_binary(name),
        segments = String.split(name, ":"),
        not match?(["admin", "api" | _rest], segments),
        held <- covering(segments),
        uniq: true,
        do: "permission:" <> held
  end

  defp covering(segments) do
    count = length(segments)

    for size <- count..1//-1,
        held <- held(Enum.take(segments, size), size == count),
        do: Enum.join(held, ":")
  end

  defp held(segments, true), do: segments |> Enum.map(&Enum.uniq([&1, "*"])) |> product()

  defp held(segments, false) do
    segments
    |> Enum.drop(-1)
    |> Enum.map(&Enum.uniq([&1, "*"]))
    |> product()
    |> Enum.map(&(&1 ++ ["*"]))
  end

  defp product(choices) do
    choices
    |> Enum.reverse()
    |> Enum.reduce([[]], fn options, tails ->
      for option <- options, tail <- tails, do: [option | tail]
    end)
  end

  defp called(nil, _first), do: nil
  defp called({module, function, args}, first), do: apply(module, function, first ++ args)

  defp text_or_nil(text) when is_binary(text) and text != "", do: text
  defp text_or_nil(_none), do: nil

  @doc """
  Splits search `hits` into the ones `reader` may read and the ones it may not: a note's hit is
  kept (its piece's own policy already filtered it), and a linked record's is kept only when its
  source's read action, run as the reader on the reader's site, answers it. One read per source
  among the hits; a source no plugin answers any more, or a read that fails, keeps none of its
  hits. Each refused hit is told on `refused_event/0` (`%{count: 1}`, `site_id`, `source`): its
  reach tags were out of date. `sources` are the sources to look the keys up in, `all/0` unless
  given.
  """
  @spec allowed([map()], MishkaAutomation.Knowledge.Reader.t(), [source()] | nil) ::
          {[map()], [map()]}
  def allowed(hits, reader, sources \\ nil) do
    readable =
      hits
      |> Enum.filter(&is_binary(&1[:record_id]))
      |> Enum.group_by(& &1.source, & &1.record_id)
      |> Enum.flat_map(fn {key, ids} ->
        Enum.map(readable(key, ids, reader, sources), &{key, &1})
      end)
      |> MapSet.new()

    {kept, refused} =
      Enum.split_with(
        hits,
        &(not is_binary(&1[:record_id]) or MapSet.member?(readable, {&1.source, &1.record_id}))
      )

    for hit <- refused,
        do:
          :telemetry.execute(@refused, %{count: 1}, %{
            site_id: reader.site_id,
            source: hit.source
          })

    {kept, refused}
  end

  defp readable(_key, [], _reader, _sources), do: []

  defp readable(key, ids, reader, sources) do
    with {:ok, %{source: source}} <- among(key, sources),
         {:ok, records} <-
           source.resource
           |> Ash.Query.for_read(source.read, %{},
             actor: Reader.reads_as(reader),
             tenant: reader.site_id
           )
           |> Ash.Query.filter(id in ^Enum.uniq(ids))
           |> Ash.Query.select([])
           |> Ash.read(page: page(source, length(ids))) do
      records |> rows() |> Enum.map(& &1.id)
    else
      _refused -> []
    end
  end

  defp lock_load(%{reach: {:locks, field}, resource: resource}) do
    case Info.calculation(resource, field) do
      nil -> []
      _calculation -> [field]
    end
  end

  defp lock_load(_source), do: []

  defp text_load(%{resource: resource, text: names}),
    do: Enum.filter(names, &Info.calculation(resource, &1))

  defp page(source, count) do
    case Info.action(source.resource, source.read).pagination do
      %{required?: true, max_page_size: max} -> [limit: min(count, max || count)]
      _optional -> false
    end
  end

  defp rows(%{results: rows}), do: rows
  defp rows(rows) when is_list(rows), do: rows

  @doc """
  Every record of `site_id` the source's read answers the system, `fields` selected beside the
  id, page by page when the read must be paged; with `since`, only those whose `updated` is at or
  after it. Used by the sweep.
  """
  @spec stream(source(), String.t(), [atom()], DateTime.t() | nil) :: Enumerable.t()
  def stream(%{source: source}, site_id, fields, since \\ nil) do
    source.resource
    |> Ash.Query.for_read(source.read, %{}, tenant: site_id, authorize?: false)
    |> since(source.updated, since)
    |> Ash.Query.select(fields)
    |> Ash.stream!(batch_size: 500, allow_stream_with: :full_read)
  end

  defp since(query, _updated, nil), do: query

  defp since(query, updated, at),
    do: Ash.Query.do_filter(query, [{updated, [greater_than_or_equal: at]}])
end
