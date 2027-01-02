# Extending Knowledge

Knowledge is Automation's memory: notes people, agents and workflows keep, the records other
extensions publish, and one search that answers each reader only what they may read
(`docs/knowledge.md`, ADR 0037). Every part of it is a plugin on a Mishka Installer event, and
Automation's own parts sit on the same events as an extension's. This page shows each kind with a
complete hook, the telemetry it is seen by, and the test kit that proves it.

The examples marked **tested** are the code of `OutsideNotes`, a small extension in this
repository written the way an outside developer writes one (`test/support/outside_notes/`, its
tests in `test/outside_notes/`). It names only Automation's published modules, the ExDoc group
"Knowledge SDK" and the test kit; `test/mishka_automation/knowledge/sdk_boundary_test.exs` fails
when it names another, or when a tested snippet here no longer matches its code.

| Kind | Event | Contract | Prove it with | Built in |
|---|---|---|---|---|
| a linked source | `"knowledge:sources"` | `MishkaAutomation.Knowledge.Source` (`mode: :linked`) | `Test.KnowledgeSourceCase` | `cms.pages` (core), `blog.posts`, `document.pages` from their own repos |
| a capturing source | `"knowledge:sources"` | `MishkaAutomation.Knowledge.Source` (`mode: :capture`) | `Test.KnowledgeSourceCase` | `text`, `link`, `file`, `chat_message`; by itself `crawl`, `feed`, `folder` |
| a parser | `"knowledge:parsers"` | `MishkaAutomation.Knowledge.Parser` | `Test.KnowledgeParserCase` | `text`, `markdown`, `html`, `csv`, `pdf`; the AI part adds `recording` |
| a cleaner | `"knowledge:cleaners"` | `MishkaAutomation.Knowledge.Cleaner` | `Test.KnowledgeCleanerCase` | `broken`, `frame_words`, `every_page`, `licence` |
| a cut rule | `"knowledge:chunkers"` | `MishkaAutomation.Knowledge.Chunker` | `Test.KnowledgeChunkerCase` | `structure`, `fixed` |
| an enricher | `"knowledge:enrichers"` | `MishkaAutomation.Knowledge.Enricher` | `Test.Knowledge` (`note!/2`, `index!/1`, `item/1`) | `lead_summary`, `language`, `private_shapes` |
| an embedder | `"knowledge:embedders"` | `MishkaAutomation.Knowledge.Embedder` | `Test.KnowledgeEmbedderCase` | `req_llm` |
| a search arm | `"knowledge:retrievers"` | `MishkaAutomation.Knowledge.Retriever` | `Test.KnowledgeRetrieverCase` | `words`, `meaning` |
| a reranker | `"knowledge:rerankers"` | `MishkaAutomation.Knowledge.Reranker` | `Test.KnowledgeRerankerCase` | `req_llm` (off until a site picks it) |
| a memory system | `"automation:memory"` | `MishkaAutomation.Knowledge.System` | `Test.KnowledgeSystemCase` | `built_in` (Postgres) |
| eval cases | `"knowledge:eval:cases"` | maps (`MishkaAutomation.Knowledge.Eval`) | `Test.KnowledgeEval` | none |

Each kind's event is handed `%{modules: [...]}` (sources also `maps: [...]`), the core's modules
first, and answers the list to use (`MishkaAutomation.Plugins`): add your own, replace a core one
with a module of the same key, or drop one. A key starts with your extension's name and a dot. A
module is a `GuardedStruct.Contract`, checked when it compiles; a module or an answer that does
not meet it is dropped and told on `[:mishka_cms, :automation_knowledge, :plugin, :dropped]`
(`MishkaAutomation.Knowledge.Parser.dropped_event/0`, metadata `module`, `what`), never kept as a
bad row. Every telemetry event is `[:mishka_cms, :automation_knowledge, ...]` and none carries a
question, a text, a title or a person's name.

The moments a plugin may change or refuse are plain hooks, each with a safe answer when a plugin
cannot run:

| Event | Handed | A plugin may | When it cannot run | Proved in |
|---|---|---|---|---|
| `"knowledge:note:before_save"` | `%{note:, text:, memory:, writer:, through:, site_id:, hold: false, refuse: nil, reason: nil}` | hold the note for a person, refuse it with a sentence | the note is held | `knowledge/before_save_test.exs` |
| `"knowledge:item:before_index"` | `%{site_id:, item:, title:, language:, blocks:, skip: nil}` | change the blocks or title, skip with a reason | the item fails, "A plugin could not check this text." | `knowledge/index_plugins_test.exs` |
| `"knowledge:item:indexed"` | `%{site_id:, item:, pieces:, written:, kept:}` | react; the answer changes nothing | nothing changes | `knowledge/index_plugins_test.exs` |
| `"knowledge:search:before"` | `%{question:, reader:, options:, refuse: nil}` | rewrite the question, lower `options.limit`, refuse | the search is refused, naming the plugin; an [optional](#a-plugin-around-a-search) one is left out and said | `knowledge/search_plugins_test.exs` |
| `"knowledge:search:after"` | `%{hits:, reader:, question:}` | drop or annotate a hit; one it adds, a whole hit, is read again as the reader | the search is refused, naming the plugin; an [optional](#a-plugin-around-a-search) one is left out and said | `knowledge/search_plugins_test.exs` |
| `"knowledge:space:before_swap"` | `%{site_id:, space:, live:, hold: nil}` | keep a new embedding space waiting with a sentence | the space waits | `knowledge/embedding_hold_test.exs` |
| `"knowledge:share:asked"`, `"knowledge:share:decided"` | `%{request:, note_id:, site_id:, from:, to:, answer:}` | tell someone, open a ticket | nothing changes | `plugin_points_test.exs` |
| `"automation:step:before_run"`, `"automation:step:after_run"` | what the step is, the run's data (`input`), the step's `context` with its person, `log`, and after it `output` and `effects` | read Knowledge for a step before it runs, or keep something after it, as Knowledge's own "Add notes and lessons" and "Write memory" do (#314, `Knowledge.StepNotes`); the data of each is in [testing-plugins.md](testing-plugins.md) | the step fails, naming the plugin | `knowledge/step_notes_test.exs` |
| `"automation:lessons:pick"` | `%{site_id:, place:, lessons:, limit:}`, the approved lessons of one place in order, before the limit | drop or reorder them; what it adds or rewrites is ignored | the lessons stay as they were | `learning/lesson_reach_test.exs` |
| `"automation:decision:answered"` | `%{card:, answer:, run_id:, site_id:, actor:, said: nil}` | hear how a person answered a decision card, as Knowledge does for a lesson (#315); a sentence in `said` ends the card's line | nothing changes | `plugin_points_test.exs`, `knowledge/lesson_test.exs` |
| `"knowledge:sections"` | `%{page:, context:, sections:}` | hide or reorder the Knowledge page's sections | the page's own order | `mishka_automation_web/knowledge_page_plugin_test.exs` |

Whatever a plugin adds never widens what a reader finds: every piece is filtered by the reader
before anything ranks it, a linked record is read again through its source's own read as the
reader, and a store's or a reranker's answer is checked before it is used.

## Set up the suite

A project's suite boots the CMS as Automation's does and plugs its hooks in per test
(`docs/testing-plugins.md`, "Set up the project's suite"). A test that plugs in is
`async: false`, since an event is the node's; the contract cases below need no plug and run async.

```elixir
defmodule MyExtension.KnowledgeTest do
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  setup :automation_site

  setup do
    :ok = plug_in("knowledge:sources", MyExtension.Knowledge.Sources)
  end
end
```

## A linked source

A linked source names an extension's Ash resource and its read action. Its records stay the
truth: Knowledge indexes what that read answers as the system (so a draft is never indexed),
follows changes by the core's `after_save` events and a sweep every 15 minutes, and answers a hit
only when the same read, as the reader, still answers it. The developer writes no search, no
chunking and no model call. **Tested:**

```elixir
defmodule OutsideNotes.Knowledge.Articles do
  use MishkaAutomation.Knowledge.Source,
    key: "outside_notes.articles",
    label: "Outside notes",
    summary: "Published articles, read only.",
    mode: :linked,
    resource: OutsideNotes.Article,
    read: :published,
    title: :title,
    text: [:body],
    format: :markdown

  @impl true
  def url(article, _site_id), do: "/notes/" <> article.slug

  @impl true
  def reach(%{private: true, author_id: author_id}), do: ["user:#{author_id}"]
  def reach(_article), do: ["public"]
end

defmodule OutsideNotes.Knowledge.Sources do
  use MishkaInstaller.Event.Hook, event: "knowledge:sources", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data) do
    mine = [OutsideNotes.Knowledge.Articles, OutsideNotes.Knowledge.Keep]
    {:reply, %{data | modules: modules ++ mine}}
  end
end
```

`reach` is the record's tags (`"public"`, `"permission:<name>"`, `"user:<id>"`) that filter before
ranking; a record holding a CMS lock says `reach: {:locks, :permissions}` instead. A tag that is
out of date costs a refill, never a leak. A package that must not depend on Automation hands the
same facts as a plain map in `maps` (`MishkaAutomation.Knowledge.Source`, with `url` and `reach` as
`{module, function, args}`). Each source becomes a memory system, picked in the memory form; a
memory of one is read only.

Two fields say how the sweep reads your records:

- `updated` (`:updated_at` by default): the attribute that says when a record last changed. Every
  15 minutes the sweep reads only the records whose `updated` moved since its last run, so give
  it an index beside the site's. Set `updated: nil` when your resource has none: every sweep then
  reads all your records, and the memory form says so beside the system's name.
- `full_sweep_hours` (24 by default): how far apart the sweep reads every record, to find the ones
  deleted with no event or no longer answered by your read. A delete action with the core's
  notifier is followed at once; give a shorter time when your records can leave the read with no
  write of their own (Document's pages leave it when another version becomes the shown one, so it
  says `full_sweep_hours: 1`).

- **Telemetry:** `[:hit, :refused]` (`site_id`, `source`) when the reader's read refused a hit its
  tags let through; `[:index]` span per record (`source`, `outcome`); `[:item, :stale]`,
  `[:item, :gone]` as records change and leave; `[:swept]` per memory swept (`read`, `followed`;
  `sweep: :changed | :full`); `[:plugin, :dropped]` (`what: :source`, `reason`)
  for a source that does not build.
- **Prove it:** `use MishkaAutomation.Test.KnowledgeSourceCase, module: ...` writes the contract
  test; `assert_indexed/3`, `refute_indexed/3`, `assert_readable/4`, `refute_readable/4` and
  `assert_reach/3` check your own resource with no database. The whole path through index and
  search is `Test.Knowledge`'s `linked_memory!/3`, `sweep!/1`, `search/3`, `assert_found/3`,
  `refute_found/3` and `refute_leaks/2`. **Tested** (`test/outside_notes/contracts_test.exs`):

```elixir
use MishkaAutomation.Test.KnowledgeSourceCase,
  async: true,
  module: OutsideNotes.Knowledge.Articles
```

## A capturing source

A capturing source keeps once what it fetches, as a note; the note is then the truth. One door
takes a capture from anything (`MishkaAutomation.Knowledge.Capture.start/4`: the Knowledge page, a
bot, later the AI step) and walks the steps of a capture. The input reaches `check/1` and
`fetch/2` with atom keys: the common `url`, `text`, `media_id`, `from`, `title`, `number`, and the
ones the source names in `inputs`. **Tested:**

```elixir
defmodule OutsideNotes.Knowledge.Keep do
  use MishkaAutomation.Knowledge.Source,
    key: "outside_notes.keep",
    label: "Keep an article",
    summary: "Keeps one article as a note, by its slug.",
    mode: :capture,
    kind: :article,
    inputs: [:slug]

  require Ash.Query

  @impl true
  def check(%{slug: slug}) when is_binary(slug) and slug != "", do: :ok
  def check(_input), do: {:error, "Name the article's slug."}

  @impl true
  def fetch(%{slug: slug}, %{actor: actor, site_id: site_id}) do
    OutsideNotes.Article
    |> Ash.Query.for_read(:published, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.filter(slug == ^slug)
    |> Ash.read_one()
    |> case do
      {:ok, %{title: title, body: body}} -> {:ok, %{title: title, text: body, format: :markdown}}
      {:ok, nil} -> {:error, "No article you may read has that slug."}
      {:error, _error} -> {:error, "The articles could not be read."}
    end
  end
end
```

`fetch/2` reads as `context.actor`, so a person never keeps what they may not read. It answers a
`format` (`:markdown`, `:html`, `:text`) or a `media_type` for bytes a parser reads, and may add
`source` and `tags`. A source that captures by itself on a schedule adds `entries/2` (and
`check_source/1` for its form): each entry a `key`, a `hash` of its text, the capturing `source`
that keeps it and its `input`; a new key is a capture, a changed hash a new version, and with
`complete: true` a key no longer found is marked gone (`MishkaAutomation.Knowledge.Source`, "A
source that captures by itself").

- **Telemetry:** `[:capture]` span (`site_id`, `source`; stop `kept`, `held`, `outcome`);
  `[:source, :capped]` when a source reached its day's cap; `[:note, :held]` when the text looks
  private.
- **Prove it:** the same `use ...KnowledgeSourceCase, module: ...` line checks it builds, has
  `fetch/2`, and that `check/1` refuses an empty input with a sentence; `assert_captured/3`
  fetches one input; `Test.Knowledge.capture!/4` runs the whole capture and its jobs.

## A parser

A parser reads bytes of its media types into blocks a cut rule can cut on structure: `heading`
(with `level`), `paragraph`, `list`, `table` and `code`. **Tested:**

```elixir
defmodule OutsideNotes.Knowledge.OrgParser do
  use MishkaAutomation.Knowledge.Parser,
    key: "outside_notes.org",
    label: "Org files",
    summary: "Reads an Org file's headings, lists and paragraphs.",
    media_types: ["text/org"]

  @impl true
  def parse(binary, _options) do
    case String.valid?(binary) do
      true -> {:ok, %{title: nil, language: nil, blocks: blocks(binary)}}
      false -> {:error, "The file is not text in UTF-8."}
    end
  end

  defp blocks(text) do
    text
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.chunk_by(&String.starts_with?(&1, "- "))
    |> Enum.flat_map(&block/1)
  end

  defp block(["- " <> _item | _rest] = items),
    do: [%{type: :list, items: Enum.map(items, &String.trim_leading(&1, "- "))}]

  defp block(lines), do: Enum.map(lines, &line/1)

  defp line("*" <> _rest = line) do
    {stars, heading} = line |> String.split(" ", parts: 2) |> List.to_tuple()
    %{type: :heading, level: min(String.length(stars), 6), text: heading}
  end

  defp line(line), do: %{type: :paragraph, text: line}
end

defmodule OutsideNotes.Knowledge.Parsers do
  use MishkaInstaller.Event.Hook, event: "knowledge:parsers", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [OutsideNotes.Knowledge.OrgParser]}}
end
```

It answers `{:ok, %{title:, language:, blocks:}}` or `{:error, sentence}` (the sentence a person
reads on the failed item), never raises, and reads no database: the index job runs it inside its
transaction.

- **A tool on the server:** a parser that runs one (the core's `pdf` runs Poppler's `pdftotext`)
  adds `ready/0`, answering `:ok` or `{:error, sentence}` with what to install. Settings,
  Knowledge, "Reading files", lists every parser as Read or Off and shows that sentence
  (`MishkaAutomation.Knowledge.Parser.states/0`). It runs at each read of that part: a `PATH`
  lookup, no query.
- **A parser of recordings** names audio types (`audio/mpeg`) and may add `seconds:`, its length,
  which the capture's step says. It is asked only in a capture a person starts, with `media_type`,
  `name`, `site_id` and `who` in its options. One that also answers `offers/1` and `model/2` (as an
  embedder does) is what "Model for voice notes" in Settings sets up; the first that names
  `audio/mpeg` counts, so give yours a priority under 90 to stand before the AI part's.
- **A file it will refuse** can be said before it is stored: `takes/1` gets the `media_type`, the
  `size` in bytes and the `site_id` of a new file, and answers `:ok` or the sentence the capture would
  end with (`MishkaAutomation.Knowledge.Parser.takes/3`).
- **Telemetry:** `[:plugin, :dropped]` (`what: :block`) for a block of another shape;
  `[:item, :failed]` (`reason: :unreadable`) for an error.
- **Prove it:** `use MishkaAutomation.Test.KnowledgeParserCase, module: ..., samples: [...]` reads a
  spread of inputs (empty, long, Arabic and Hebrew letters, broken bytes) with no database query,
  and your samples, each `{binary, block types}`. **Tested:**

```elixir
use MishkaAutomation.Test.KnowledgeParserCase,
  async: true,
  module: OutsideNotes.Knowledge.OrgParser,
  samples: [
    {"* Refunds\nWithin 14 days.\n- Ask the desk\n- Wait for the mail",
     [:heading, :paragraph, :list]}
  ]
```

## A cleaner

A cleaner leaves out of a captured text what says nothing, before the note is kept, and says why. It is handed the blocks the
parser read and a context: the `source` (`"link"`, `"crawl"`...), its `media_type`, `title`, `language` and `address`, and in
`frame` the words of what stands on most pages of the source. It answers the blocks that stay, in their order, and each one it
left out with a reason a person reads. **Tested:**

```elixir
defmodule OutsideNotes.Knowledge.NoPriceTable do
  use MishkaAutomation.Knowledge.Cleaner,
    key: "outside_notes.no_price_table",
    label: "Old price tables",
    summary: "Leaves out a table of prices that ended."

  @impl true
  def clean(blocks, _context) do
    {ended, kept} = Enum.split_with(blocks, &ended?/1)
    {:ok, kept, Enum.map(ended, &%{block: &1, why: "a price table that ended"})}
  end

  defp ended?(%{type: :table, header: header}) when is_list(header), do: "Ended" in header
  defp ended?(_block), do: false
end
```

Its hook is `OutsideNotes.Knowledge.Cleaners` on `"knowledge:cleaners"`, the same three lines as the parser's. The cleaners run
one after the other, until none of them leaves anything out any more.

- **What it may not do:** change a code block or a table (it may leave one out), or leave a block out without a reason. Its
  answer is then not used.
- **When it fails** the text stays as it was, and the capture's Clean step names it.
- **Nothing is lost:** what it left out is kept with the note's version, and a person can bring it back.
- **No model:** it reads the blocks it is handed and nothing else, no database and no service.
- **Telemetry:** `[:plugin, :dropped]` (`what: :clean`) for an answer that is not used.
- **Prove it:** `use MishkaAutomation.Test.KnowledgeCleanerCase, module: ..., goes: [...], stays: [...]`.
  **Tested:** `OutsideNotes.NoPriceTableContractTest` in `test/outside_notes/contracts_test.exs`.

## A cut rule

A chunker cuts a parsed text's blocks into pieces, each `%{text:, heading_path:}` and, when it
repeats the end of the one before, `overlap:` (characters). It is pure: no database, no service.
The memory's settings give `target`, `overlap`, `least` and `max` tokens (300, 30, 15, 512), counted as
Knowledge counts them (`MishkaAutomation.Knowledge.Tokens.estimate/1`). **Tested:**

```elixir
defmodule OutsideNotes.Knowledge.BySection do
  use MishkaAutomation.Knowledge.Chunker,
    key: "outside_notes.by_section",
    label: "One piece a section",
    summary: "Keeps each section as one piece, cut where it is too long."

  alias MishkaAutomation.Knowledge.Tokens

  @impl true
  def chunk(blocks, settings) do
    blocks
    |> Enum.reduce({[], []}, &section/2)
    |> elem(1)
    |> Enum.reverse()
    |> Enum.flat_map(fn {path, words} -> pieces(path, Enum.reverse(words), settings.max) end)
  end

  defp section(%{type: :heading, level: level, text: text}, {path, sections}) do
    path = Enum.take(path, level - 1) ++ [text]
    {path, [{path, []} | sections]}
  end

  defp section(block, {path, [{path, words} | sections]}),
    do: {path, [{path, Enum.reverse(block_words(block), words)} | sections]}

  defp section(block, {path, sections}),
    do: {path, [{path, Enum.reverse(block_words(block))} | sections]}

  defp block_words(%{type: :list, items: items}), do: Enum.flat_map(items, &Tokens.words/1)

  defp block_words(%{type: :table, header: header, rows: rows}),
    do:
      Enum.flat_map([header || [] | rows], &Enum.flat_map(&1, fn cell -> Tokens.words(cell) end))

  defp block_words(%{text: text}), do: Tokens.words(text)

  defp pieces(_path, [], _max), do: []

  defp pieces(path, words, max) do
    words
    |> Enum.chunk_while("", &fill(&1, &2, max), &rest/1)
    |> Enum.map(&%{text: &1, heading_path: path})
  end

  defp fill(word, "", _max), do: {:cont, word}

  defp fill(word, text, max) do
    longer = text <> " " <> word

    case Tokens.estimate(longer) <= max do
      true -> {:cont, longer}
      false -> {:cont, text, word}
    end
  end

  defp rest(""), do: {:cont, ""}
  defp rest(text), do: {:cont, text, ""}
end
```

Every word of the text lands in a piece and none is over `max`. Its hook is
`OutsideNotes.Knowledge.Chunkers` on `"knowledge:chunkers"`, the same three lines as the
parser's. The index settings' `chunker` key picks one (`config :mishka_automation, MishkaAutomation.Knowledge.Index, chunker: "my_extension.by_paragraph"`).

- **Telemetry:** `[:plugin, :dropped]` (`what: :piece`) for a piece of another shape or over `max`.
- **Prove it:** `use MishkaAutomation.Test.KnowledgeChunkerCase, module: ...` cuts headings over
  long paragraphs, a table of 200 rows, a long code block, Arabic text and nothing at all, with the
  default and small sizes, and checks no piece is empty, over `max`, dropped, or loses a word.
  **Tested:** `use MishkaAutomation.Test.KnowledgeChunkerCase, async: true, module: OutsideNotes.Knowledge.BySection`.

## An enricher

An enricher adds facts to an item before its pieces are kept: summary, language, tags, and which
private shapes it holds. It runs after the core's, in order; a fact a person wrote is theirs.
**Tested:**

```elixir
defmodule OutsideNotes.Knowledge.Glossary do
  use MishkaAutomation.Knowledge.Enricher,
    key: "outside_notes.glossary",
    label: "Glossary words",
    summary: "Tags a text with the shop's glossary words it uses."

  @glossary MapSet.new(~w(refund refunds invoice shipping parcel))

  @impl true
  def enrich(facts, pieces, _context) do
    found =
      pieces
      |> Enum.flat_map(&OutsideNotes.words(&1.text))
      |> Enum.filter(&MapSet.member?(@glossary, &1))

    %{facts | tags: Enum.uniq(facts.tags ++ found)}
  end
end
```

It is handed `%{title:, summary:, language:, tags:, private: []}`, the pieces and a context, and
answers the facts, keeping any other key it finds in them. The context holds `site_id`, and
`via: :capture` while a note is captured: one that costs something works only then, since a linked
record and everything indexed again pass through here too. `private` takes `:key`, `:email` and
`:phone`: a text with any of them is not sent to the site's model (the AI part's enricher runs last,
priority 90). Tags given here stay, in the place of the model's.

- **Telemetry:** `[:plugin, :dropped]` (`what: :facts`) for an answer that is not facts.
- **Prove it:** there is no case of its own: an enricher is proved on a real index with
  `Test.Knowledge`. **Tested** (`test/outside_notes/knowledge_test.exs`):

```elixir
:ok = plug_in("knowledge:enrichers", OutsideNotes.Knowledge.Enrichers)
note =
  note!(memory,
    title: "Refund desk",
    text: "Every refund needs its invoice.",
    actor: ctx.admin
  )

index!(ctx.site)
assert Enum.sort(item(note).tags) == ["invoice", "refund"]
```

## An embedder

An embedder turns texts into vectors, so search finds a note by meaning as well as by its words.
None is needed: a site with no embedder searches by words. It lists its models and embeds a batch,
and calls its service and nothing else (no row, no cache, no retry: the embed job retries).
**Tested:**

```elixir
defmodule OutsideNotes.Knowledge.Embedder do
  use MishkaAutomation.Knowledge.Embedder,
    key: "outside_notes.hashed",
    label: "Hashed words",
    summary: "Embeds a text by its words, hashed into 64 numbers, on this server."

  @dimensions 64

  @impl true
  def models(_context) do
    [
      %{
        id: "hashed-64",
        label: "Hashed words, 64",
        dimensions: @dimensions,
        max_batch: 32,
        max_tokens: 512,
        price: 0.0
      }
    ]
  end

  @impl true
  def embed(texts, %{model: "hashed-64"}, _context) do
    words = Enum.map(texts, &OutsideNotes.words/1)
    tokens = Enum.sum_by(words, &length/1)

    {:ok, %{vectors: Enum.map(words, &vector/1), tokens: tokens, cost: 0}}
  end

  def embed(_texts, %{model: model}, _context), do: {:error, "There is no model #{model}."}
end

defmodule OutsideNotes.Knowledge.Embedders do
  use MishkaInstaller.Event.Hook, event: "knowledge:embedders", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [OutsideNotes.Knowledge.Embedder]}}
end
```

`embed/3` is handed the texts, `%{model:, purpose:, dimensions:}` (`purpose` is `:document` for a
piece, `:query` for a question) and `%{site_id:, settings:}`, and answers
`{:ok, %{vectors:, tokens:, cost:}}`, `{:snooze, seconds}` when the provider asks to slow down, or
`{:error, sentence}`. A `settings:` guarded_struct module gives the space its own options (a
connection's name, a region); `models/1`, and an optional `model/2` for one that is not listed, are
handed `%{site_id:, settings:}` too. A site picks a model in Settings; a change of model builds a new
space beside the live one, and it goes live only when it is whole, the eval suite passed on it and
no `"knowledge:space:before_swap"` plugin held it.

- **Telemetry:** `[:embed]` span (start `site_id`, `embedder`, `model`, `purpose`, `count`; stop
  `count`, `tokens`, `cost`, `outcome` `:ok | :snoozed | :failed`); `[:plugin, :dropped]`
  (`what: :vectors`) for a count or size that does not match; `[:space, :swapped]`,
  `[:space, :held]`.
- **Prove it:** `use MishkaAutomation.Test.KnowledgeEmbedderCase, module: ..., settings: ..., model: ...`
  checks it names itself and each model, and that three texts (one Arabic, one long) answer three
  vectors of one size, told on the span. The whole path is `Test.Knowledge.space!/3` (start a site
  on your embedder), `index!/1` and `embed!/1`; `stub_embedder/3` starts a site on a test embedder
  whose "meaning" the test decides. **Tested:**

```elixir
use MishkaAutomation.Test.KnowledgeEmbedderCase,
  async: true,
  module: OutsideNotes.Knowledge.Embedder
```

### An in-process model (example)

This is an **example**, not tested here: Automation does not depend on Bumblebee. A model that
runs inside the server (Bumblebee with Nx and EXLA, loaded once in your application's supervision
tree as an `Nx.Serving` named `MyExtension.Embeddings`) is an embedder like any other:

```elixir
defmodule MyExtension.Knowledge.LocalEmbedder do
  use MishkaAutomation.Knowledge.Embedder,
    key: "my_extension.local",
    label: "On this server",
    summary: "Embeds with a small model that runs inside the server."

  @impl true
  def models(_context),
    do: [%{id: "bge-small-en-v1.5", dimensions: 384, max_batch: 32, max_tokens: 512, price: 0.0}]

  @impl true
  def embed(texts, %{model: "bge-small-en-v1.5"}, _context) do
    vectors =
      MyExtension.Embeddings
      |> Nx.Serving.batched_run(texts)
      |> Enum.map(&Nx.to_flat_list(&1.embedding))

    {:ok, %{vectors: vectors, tokens: Enum.sum_by(texts, &length(String.split(&1))), cost: 0}}
  end
end
```

The serving itself is built once with `Bumblebee.load_model/1`, `Bumblebee.load_tokenizer/1` and
`Bumblebee.Text.text_embedding/3` (`output_pool: :mean_pooling`, `embedding_processor: :l2_norm`),
started as `{Nx.Serving, serving: serving, name: MyExtension.Embeddings, batch_size: 32}`. A
size of 384 has an index, so the search stays fast.

## A search arm

A retriever is one arm of search: it gets a query on `MishkaAutomation.KnowledgePiece` that already
holds the reader's filter, and answers the best pieces read through it, at most `limit`. Reading
through `base` is the contract: the filter runs in the database before anything is ranked.
**Tested:**

```elixir
defmodule OutsideNotes.Knowledge.Titles do
  use MishkaAutomation.Knowledge.Retriever,
    key: "outside_notes.titles",
    label: "Titles",
    summary: "Finds the pieces whose title holds the question's longest word."

  require Ash.Query

  @impl true
  def retrieve(_base, %{terms: []}, _options), do: {:ok, %{pieces: [], looked_in: nil}}

  def retrieve(base, %{terms: terms}, %{limit: limit}) do
    pattern = "%" <> Enum.max_by(terms, &String.length/1) <> "%"

    base
    |> Ash.Query.filter(ilike(title, ^pattern))
    |> Ash.Query.limit(limit)
    |> Ash.read()
    |> case do
      {:ok, pieces} -> {:ok, %{pieces: pieces, looked_in: nil}}
      {:error, error} -> {:error, error}
    end
  end
end

defmodule OutsideNotes.Knowledge.Retrievers do
  use MishkaInstaller.Event.Hook, event: "knowledge:retrievers", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [OutsideNotes.Knowledge.Titles]}}
end
```

Its answer is fused with the other arms by reciprocal rank fusion (`k = 60`); `ready?/1`
(optional) says whether it can answer for a site now.

- **Telemetry:** the `[:search]` span (start `site_id`, `caller`; stop `hits`, `arms`, `dropped`,
  `mode`); an arm that fails is left out and the others answer.
- **Prove it:** `use MishkaAutomation.Test.KnowledgeRetrieverCase, module: ...` writes the same
  words into notes of two sites and two scopes and asserts every piece it answers is one its reader
  may read, at most `limit`. **Tested:**
  `use MishkaAutomation.Test.KnowledgeRetrieverCase, async: true, module: OutsideNotes.Knowledge.Titles`.

## A plugin around a search

A hook on `"knowledge:search:before"` or `"knowledge:search:after"` is a **gate**: when it raises,
throws, exits, or answers what its event does not take, the search is refused and the reader reads
"Refused: a plugin failed: <plugin>.". The plugins after it do not run, and a step does not try
again. Nothing is needed for that: it is what you get without asking. This one keeps supplier prices
from everybody but the buyers, so on the day it breaks nobody sees a price:

```elixir
defmodule MyExtension.Knowledge.HidePrices do
  use MishkaInstaller.Event.Hook, event: "knowledge:search:after", initial: %{priority: 50}

  @impl true
  def call(%{hits: hits, reader: reader} = data) do
    case MyExtension.buyer?(reader.actor) do
      true -> {:reply, data}
      false -> {:reply, %{data | hits: Enum.reject(hits, &(&1.title =~ "Supplier"))}}
    end
  end
end
```

A hook that only makes a search better says so with `optional?/0`. When it fails it is left out, the
search goes on without it, and the answer's `said` tells the reader: "A plugin failed and was left
out: <plugin>.":

```elixir
defmodule MyExtension.Knowledge.Synonyms do
  use MishkaInstaller.Event.Hook, event: "knowledge:search:before", initial: %{priority: 20}

  def optional?, do: true

  @impl true
  def call(%{question: question} = data),
    do: {:reply, %{data | question: String.replace(question, ~r/\btee\b/u, "t-shirt")}}
end
```

- **Right for** synonyms, a spelling fix, another order of the hits, a note of your own on each (a
  new key; a hit's own fields stay as they are).
- **Not for** anything a reader must not see, a rule of who may ask what, or a lower limit. An
  optional plugin that refuses, lowers `options.limit`, halts the chain, empties the question, or
  drops, adds or changes a hit fails each time: its answer is not used and it is said to be left
  out, so its own test shows the mistake on the first run.
- **The order counts:** a gate that judges the question's words gets a higher `priority` number than
  the plugins that change them, so it judges the question that is searched.
- **A slow one:** a call of your own that times out is a failure like any other. Give each call you
  make a short timeout: Knowledge sets none around a plugin. The hook runs in the search's own
  process, so start work of your own unlinked (`Task.Supervisor.async_nolink/2`): a linked process
  that crashes ends the search with it, and nobody gets an answer.
- **Telemetry:** `[:plugin, :failed]` (`event`, `plugin`, `optional`, `site_id`, `caller`). The
  server log names the plugin and where in it the failure happened, never its message, the question
  or a hit.
- **Prove it:** `docs/testing-plugins.md`, "A plugin around a search".

## A reranker

A reranker orders the best verified hits again (the best 30). It never widens what a reader finds:
it is handed only hits the search already answered, its answer is checked (an index that is not
one of the documents, or one named twice, is dropped), and a call that fails keeps the fused
order. None is on until a site picks one. **Tested:**

```elixir
defmodule OutsideNotes.Knowledge.Reranker do
  use MishkaAutomation.Knowledge.Reranker,
    key: "outside_notes.overlap",
    label: "Shared words",
    summary: "Puts first the hits that share the most words with the question."

  @impl true
  def models(_context), do: [%{id: "overlap", label: "Shared words"}]

  @impl true
  def rerank(question, documents, %{model: "overlap"}, _context) do
    asked = question |> OutsideNotes.words() |> MapSet.new()

    ranked =
      documents
      |> Enum.with_index()
      |> Enum.map(fn {document, index} -> %{index: index, score: shared(document, asked)} end)
      |> Enum.sort_by(& &1.score, :desc)

    {:ok, ranked}
  end

  def rerank(_question, _documents, %{model: model}, _context),
    do: {:error, "There is no model #{model}."}
end

defmodule OutsideNotes.Knowledge.Rerankers do
  use MishkaInstaller.Event.Hook, event: "knowledge:rerankers", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [OutsideNotes.Knowledge.Reranker]}}
end
```

`rerank/4` is handed the question, the documents (each hit's title and passages, in the fused
order), `%{model:}` and `%{site_id:, settings:}`, and answers `{:ok, [%{index:, score:}]}` best
first or `{:error, sentence}`. A site's pick is kept in the core's settings
(`MishkaAutomation.Knowledge.Reranker.pick/3`); `search(..., rerank: false)` skips it.

- **Telemetry:** `[:rerank]` span (start `site_id`, `reranker`, `model`; stop `count`, `outcome`
  `:ok | :failed`); `[:plugin, :dropped]` (`what: :order` or `:answer`).
- **Prove it:** `use MishkaAutomation.Test.KnowledgeRerankerCase, module: ..., model: ..., settings: ...`
  checks it names itself and its model, ranks three documents by their places, and that Knowledge
  answers each place once whatever it said. The whole path is `Test.Knowledge.reranker!/3`.
  **Tested:**

```elixir
use MishkaAutomation.Test.KnowledgeRerankerCase,
  async: true,
  module: OutsideNotes.Knowledge.Reranker,
  model: "overlap"
```

## A memory system

A memory system is where a memory's pieces are kept and searched: a vector database, for one. It
answers the four calls the board names (keep, search, read, forget); everything else stays
Knowledge's: the notes, their items, scopes, sharing, the run record and the one door of search.

```elixir
defmodule MyExtension.Knowledge.Qdrant do
  use MishkaAutomation.Knowledge.System,
    key: "my_extension.qdrant",
    label: "Qdrant",
    store: "a Qdrant collection",
    summary: "Keeps pieces and vectors in a Qdrant collection per site."

  @impl true
  def keep(pieces, context), do: MyExtension.Qdrant.replace(context.site_id, context.item_id, pieces)

  @impl true
  def search(%{words: words, vector: vector, filter: filter, limit: limit}, context),
    do: MyExtension.Qdrant.query(context.site_id, words, vector, filter, limit)

  @impl true
  def read(item_ids, context), do: MyExtension.Qdrant.pieces(context.site_id, item_ids)

  @impl true
  def forget(item_ids, context), do: MyExtension.Qdrant.delete(context.site_id, item_ids)
end
```

**`filter` (`MishkaAutomation.Knowledge.System.Filter`) is applied before anything is ranked**, so
a strict reader still gets `limit` pieces they may read. Knowledge never trusts a store: each
piece it answers is checked against the same filter as data, and every candidate's item is read
again as the reader in Postgres. A runnable store is `test/support/knowledge_reference_system.ex`.

- **Telemetry:** `[:plugin, :dropped]` (`what: :piece`) for a piece the reader's filter does not
  match; the `[:search]` span counts it in `dropped`.
- **Prove it:** `use MishkaAutomation.Test.KnowledgeSystemCase, module: ...` runs Knowledge's
  whole search suite on memories kept in your store: two sites, projects, the scope ladder,
  personal notes, archived and not fresh items, picked memories, the filter before the limit, an
  edit. The store must be running for the suite (a container, a local server).

## Eval cases

A plugin ships the questions its records must answer, so every site's Knowledge suite, the row
"Knowledge search" of the Evals page, measures them. A case passes when an expected record is within its `within` (3) hits. **Tested:**

```elixir
defmodule OutsideNotes.Knowledge.EvalCases do
  use MishkaInstaller.Event.Hook, event: "knowledge:eval:cases", initial: %{priority: 50}

  @impl true
  def call(%{cases: cases} = data) do
    mine = [
      %{
        name: "outside_notes: refund time",
        question: "how long do refunds take",
        expect: [%{slug: "refunds"}],
        source: "outside_notes.articles"
      }
    ]

    {:reply, %{data | cases: cases ++ mine}}
  end
end
```

The event is handed `%{site_id:, suite: %{id:, part:, name:}, cases: []}`. `expect` names a note
(`note_id`), a record (`record_id`), an item, a `title`, an `address` or a `slug`; `source` asks
that source's memories. A person may hold a plugin's case back, never change it; one a plugin no
longer ships is removed. The event is Knowledge's own short door to the evals; a check, a report or a
suite of your own is [evals-plugins.md](evals-plugins.md).

- **Telemetry:** `[:eval]` span (start `site_id`, `suite_id`, `subject`, `why`; stop `cases`, `passing`,
  `recall`, `mrr`, `mode`, `outcome`); `[:plugin, :dropped]` (`what: :eval_case`).
- **Prove it:** `Test.KnowledgeEval`'s `suite!/3`, `run!/2` and `assert_case/3`.

## The whole path in one test

`test/outside_notes/knowledge_test.exs` plugs `OutsideNotes` in through its hooks and proves it
with the kit alone:

```elixir
test "a published article is found and cited; a draft never; a private one only by its author",
     ctx do
  assert sweep!(ctx.site) == 3

  ctx.reader
  |> search("refunds")
  |> assert_found(ctx.refunds, within: 1)
  |> refute_found(ctx.draft)
  |> refute_found(ctx.private)
  |> refute_leaks(ctx.reader)
end

test "its reranker orders the hits, and a search may still skip it", ctx do
  :ok = reranker!(ctx.site, "outside_notes.overlap")
  ranked = search(ctx.reader, "refund money back", limit: 2)
  assert ranked.reranked
end

test "the eval cases it ships run on the site's suite and pass", ctx do
  :ok = plug_in("knowledge:eval:cases", OutsideNotes.Knowledge.EvalCases)
  sweep!(ctx.site)

  run = ctx.site |> suite!(ctx.admin) |> run!()
  assert_case(run, "outside_notes: refund time", passed: true, rank: 1)
end
```

## What every plugin keeps

- It reads and writes nothing its reader may not: a source's read runs as the reader, a capture's
  fetch as the person who asked, an arm through the reader's filter.
- It names no secret: a key lives in a site connection (`settings` names the connection), never in
  a hook, a telemetry event or a sentence.
- A plugin that is slow or down never empties a search: an arm, a store or a reranker that fails
  is left out and the rest answers. A plugin around a search is a gate: one that fails refuses it,
  unless it says it is optional.
- Nothing a plugin answers is cached by Knowledge, so a plugin started or stopped is seen at once.
