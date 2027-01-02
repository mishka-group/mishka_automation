# Knowledge: the plan and the research behind it

For the agent that builds Knowledge and the developer who extends it. Knowledge is the memory of
Mishka Automation: what a person, a source or an agent keeps once, and what a run, an agent over
the MCP hub or a person finds later, inside what they may read. This page says what was decided
and why, from the newest primary sources (read 2026-12-19). The build order is the plan issue
#228 and its sub-issues; the decisions in short are ADR 0037; the pages are #39 (Knowledge) and
#68 (one note). Each section says when it is built.

**Status:** current through #244: every part below marked "As built" or "built" says what the
code does; the scale proof (#245) and the stages after it (#246, #247) are still the plan. The
guide for a plugin's author is `docs/knowledge-plugins.md`.

## What the owner asked (2026-12-19)

- Every part is a plugin on a mishka_installer event, with telemetry: sources, parsing, chunking,
  embedding, the store, retrieval, reranking.
- It is an SDK, like the MCP hub: another developer adds a part with one module and proves it with
  a test kit. A plugin developer never touches a model.
- It works with no AI key (Postgres full text) and gets better when an embedder is set.
- A search never answers a piece of a record its reader may not read. Scopes are site, project
  and personal; a master reaches every site, one site at a time.
- It is connected: MCP tools, Lua, a workflow step, later the AI step.
- It is measured: an eval suite says how often the right note is found.
- The pages are the design boards, built with mishka_gervaz, with real data.
- It holds at millions of pieces.

## The words

| Word | Means |
|---|---|
| Memory | A shelf of notes with its own readers and writers: shared with the site, of one project, or one person's. Not a memory run (`GLOSSARY.md`). |
| Note | One kept thing a person, a source or an agent saved: a title, a summary, tags, a text, a scope. An edit adds a version. |
| Source | What brings text in. A **capturing** source makes notes (a link, a pasted text, a file, a chat message, a crawl, a feed, a folder, a chat room). A **linked** source indexes an extension's own records where they are (published pages, posts, documents) and makes no note. |
| Item | One indexed thing: the live version of a note, or one record of a linked source. Every source ends in items, so the rest of the pipeline has one shape. |
| Piece | A part of an item's text, about 300 tokens, with its place and its heading path. Search finds pieces and answers items. |
| Embedder | A plugin that turns texts into vectors. None is needed. |
| Space | The vectors of one embedder model on one site. A change of model builds a new space beside the old one. |
| Memory system | Where pieces and vectors are kept and searched. Built in: Postgres. A plugin adds another. |
| Reader | Who a search runs for: the person, the site, and when a run asks, its project, workflow, run and step. |
| Reach | The short tags on a piece that say who may find it (`public`, `permission:<name>`, `user:<id>`), used to filter before ranking. |

## The libraries, and what each already does

Read from `deps/` at the versions in `mix.lock` and from each project's newest source.

| Library | What we use | What we do not, and why |
|---|---|---|
| Ash 3.42, AshPostgres 2.16 | Resources, policies as query filters, `:vector` and `AshPostgres.Tsvector` types, `vector_cosine_distance`, `fragment` for full text, `custom_indexes`, `custom_statements`, `create_table_options` for partitions | — |
| AshOban 0.10 | A trigger per job kind (index an item, embed a batch, run a source, purge, run a suite), `list_tenants`, the actor persister | — |
| Ash AI 1.5.6 | `AshAi.EmbeddingModel` as the shape our embedder contract mirrors; the hub already runs on it | **`vectorize` is not used.** It fixes one model and its size per resource at compile time (`embedding_model {Module, opts}`, the column is `vector(N)`), and embeds whole attributes of a row. Here a site picks its model in Settings, a model changes without a deploy, a text is cut into pieces first, and an embedder is a plugin. |
| ReqLLM 1.33, llm_db | `ReqLLM.embed/3` with `return_usage: true` (tokens and cost) for every provider that has embeddings (OpenAI, Google, Mistral, Bedrock, Azure, OpenRouter, and the local `ollama`, `lmstudio`, `vllm`); `ReqLLM.rerank/2`; `ReqLLM.available_models(require: [embeddings: true])` for the model picker; prices and sizes from llm_db | No call to a provider's API by hand |
| pgvector 1.0.0 (2026-12-08) | `vector` storage, `halfvec` HNSW indexes, iterative index scans (search sets them on itself, since 0.8 ships them off), cosine distance | IVFFlat: it needs rows before it is built and lists retuned as it grows; HNSW has the better speed for recall and needs neither |
| Postgres 18 | `tsvector` with weights, `ts_rank_cd`, GIN, hash partitions | An outside search server |
| mishka_installer | Every plugin kind and every moment below | A registry of our own |
| guarded_struct | Every contract (`GuardedStruct.Contract`), every settings shape and every answer | `defstruct` |
| Oban 2.24 | Queues, unique jobs, snooze | Pro features (global rate limits): not needed, see "Back-pressure" |
| mishka_gervaz | Every table, form, filter and search box, on streams, async and realtime | Hand-written forms |
| Jido 3 | The two step types are Jido Actions like every step type | `jido_memory` 1.0.2: it needs Jido 2.4, keeps records by namespace with no site or policy, and says itself it is "not pgvector" and not a semantic memory. A provider for it that reads Knowledge can come with the AI step. `jido_eval`: planned for deprecation by its authors; our measures are rank arithmetic and need no judge. |

## The pipeline

```
 source ──▶ parse ──▶ chunk ──▶ enrich ──▶ pieces (full text) ──▶ embed ──▶ vectors
   │                                              │                          │
   └── item (hash, reach, state)                  └────── search as the reader ──────┘
                                                  words ─┐
                                                         ├─▶ fuse ─▶ verify ─▶ rerank ─▶ hits with citations
                                                  meaning ┘
```

Each box is a plugin kind found through `MishkaAutomation.Plugins`, the same way step types are:
the core's modules first, then every module a hook hands back on the kind's event. A module is a
`GuardedStruct.Contract` (`use Kind, key: ..., label: ..., summary: ...`), checked when it
compiles.

| Kind | Event | Contract | Built in |
|---|---|---|---|
| Source | `"knowledge:sources"` | `MishkaAutomation.Knowledge.Source` | `text`, `link`, `file`, `chat_message`, `crawl`, `feed`, `folder`, `chat_room`; linked: none here (the core's `cms.pages`, Blog's `blog.posts` and Document's `document.pages` plug in from their own repositories) |
| Parser | `"knowledge:parsers"` | `MishkaAutomation.Knowledge.Parser` | `text`, `markdown`, `html`, `csv`, `pdf`; the AI part adds `recording` |
| Cleaner | `"knowledge:cleaners"` | `MishkaAutomation.Knowledge.Cleaner` | `broken`, `frame_words`, `every_page`, `licence` |
| Chunker | `"knowledge:chunkers"` | `MishkaAutomation.Knowledge.Chunker` | `structure` (default), `fixed` |
| Enricher | `"knowledge:enrichers"` | `MishkaAutomation.Knowledge.Enricher` | `lead_summary`, `language`, `private_shapes` |
| Embedder | `"knowledge:embedders"` | `MishkaAutomation.Knowledge.Embedder` | `req_llm` |
| Memory system | `"automation:memory"` | `MishkaAutomation.Knowledge.System` | `built_in` (Postgres) |
| Retriever | `"knowledge:retrievers"` | `MishkaAutomation.Knowledge.Retriever` | `words`, `meaning` |
| Reranker | `"knowledge:rerankers"` | `MishkaAutomation.Knowledge.Reranker` | `req_llm` (off until a model is picked) |

`"automation:memory"` keeps the name the Knowledge board shows in its "Add a system through a
plugin" drawer.

Moments a plugin may change or refuse, each a plain hook with a `cannot_run:` answer that keeps
the safe side (a search a plugin could not judge is refused, a save is held):

| Event | Handed | A plugin may |
|---|---|---|
| `"knowledge:note:before_save"` | the note's fields, the writer, the memory | hold it for a person, refuse it with a sentence |
| `"knowledge:item:before_index"` | the item and its parsed text | change the text, skip it with a reason |
| `"knowledge:item:indexed"` | the item, its piece count | react (never changes the index) |
| `"knowledge:search:before"` | the query, the reader, the options | rewrite the query, lower the caps, refuse; one that fails refuses the search, unless it is optional (below) |
| `"knowledge:search:after"` | the hits, the reader | drop or annotate a hit; a hit it adds is verified like any other; one that fails refuses the search, unless it is optional |
| `"knowledge:share:asked"`, `"knowledge:share:decided"` | the request | tell someone, open a card |
| `"knowledge:space:before_swap"` | the new space, its eval result | hold the swap |
| `"knowledge:eval:cases"` | the suite | add the cases a plugin ships |

A search fails closed (#299): a plugin of `"knowledge:search:before"` or `"knowledge:search:after"`
that fails refuses it, "Refused: a plugin failed: <plugin>.", on the page, in a step, in a script,
on the hub and in an eval, since it may be the one that hides what the reader must not see. A plugin
whose module exports `optional?/0` answering `true` is left out instead and the answer's `said`
names it; it may only improve a search, never narrow it (`docs/knowledge-plugins.md`, "A plugin
around a search").

### Telemetry

`[:mishka_cms, :automation_knowledge, …]`, listed in the moduledoc of the module that emits each
one. No event carries a query, a text, a title or a person's name.

| Event | Kind | Says |
|---|---|---|
| `:index` | span | one item: `site_id`, `source`, `memory_id`, pieces written, pieces kept by hash, `outcome` |
| `:capture` | span | one capture or one run of a source: `source`, kept, held back, over the cap |
| `:embed` | span | one batch: `embedder`, `model`, `count`, `tokens`, `cost`, `outcome` (`:ok`, `:snoozed`, `:held`, `:failed`) |
| `:search` | span | `site_id`, `caller` (`:page`, `:step`, `:hub`, `:lua`), `mode` (`:words`, `:hybrid`), arms run, hits, the hits a `"knowledge:search:after"` plugin or the verify step dropped |
| `:rerank` | span | `reranker`, `count`, `outcome` (`:ok`, `:held`, `:failed`) |
| `:eval` | span | one run of a suite: cases, passing, `recall`, `mrr` |
| `[:item, :stale]`, `[:item, :failed]`, `[:item, :gone]` | moment | a record changed, an index failed, a record left its source |
| `[:hit, :refused]` | moment | a piece passed the filter and its source's policy refused the reader: a reach tag is out of date |
| `[:note, :held]`, `[:source, :capped]` | moment | a note waits for a person; a source reached its day's cap |
| `[:space, :swapped]` | moment | a new embedder model went live |
| `[:searches, :purged]` | moment | one slice of the search log past the site's days: `count`, `site_id` |
| `[:plugin, :dropped]` | moment | a module or a map that does not meet its contract |
| `[:plugin, :failed]` | moment | a plugin around a search failed: `event`, `plugin`, `optional` (left out) or not (the search was refused), `site_id`, `caller` |

### Sources

A capturing source hands text once and the note is then the truth: a later change of the page or
the message does not change the note (#39). A linked source follows its records: the record is the
truth and the index is only a search index, so nothing is listed as a note and the memory is read
only.

A linked source is one plain map on `"knowledge:sources"` for a package that must not depend on
Automation (built, #239), or the same facts as a module (`use MishkaAutomation.Knowledge.Source`,
with `url/2` and `reach/1` as functions):

```elixir
defmodule MyDocs.Knowledge do
  use MishkaInstaller.Event.Hook, event: "knowledge:sources", initial: %{priority: 50}

  @impl true
  def call(%{maps: maps} = data) do
    pages = %{
      key: "my_docs.pages", label: "My Docs", summary: "Published pages, read only",
      mode: :linked, resource: MyDocs.Page, read: :public_list,
      title: :title, text: [:body], format: :html,
      url: {MyDocs.Paths, :page, []}, reach: {:locks, :permissions}
    }

    {:reply, %{data | maps: maps ++ [pages]}}
  end
end
```

The event hands `%{modules: [...], maps: [...]}`. A map that does not build, or names a resource,
read or field that is not there, is dropped with `[:plugin, :dropped]` (`what: :source`) and its
reason. Each source becomes a memory system (`Knowledge.Systems`), picked in the memory form; a
memory of one keeps no notes.

`reach` is a list, `{module, function, args}` called with the record, or `{:locks, field}`: an
attribute or a calculation holding a CMS lock (a list of permission names), turned into the tags
of every name a reader may hold that covers it, wildcards included (`Source.lock_reach/1`, proven
against `AccessPermissions.covers?/2` by a property). Blog uses `{:locks, :permissions}`, Document
`{:locks, :effective_permissions}` (the lock a page inherits).

That is all the developer writes. Knowledge reads the records through the named read action as
the system (so a draft is never indexed), page by page when the read must be paged, cuts,
embeds, follows changes, and at search time reads the best candidates again through the same
action as the reader.

A capturing source (built, #237) is a module with `fetch/2` (and `check/1` for its input) on the
same event: `text`, `link`, `file` and `chat_message` are Automation's own. One door,
`Knowledge.Capture.start/4`, takes a capture from anything that has one (the Knowledge page, a
bot, later the AI step): it writes a `KnowledgeCapture` row and its job (`:run`, on
`knowledge_index`) walks six steps, each written on the row as it is reached
(`steps`, a list of `%{key, state, said, values}`), so a page follows it by the row's broadcast.
The note waits in the person's notebook until they say where it belongs: the project or one
workflow (`KnowledgeNote :place`, only to a project memory they may write), only them, or the
whole site, which keeps it theirs and waits for the share request (#235). A capture whose text
looks private is held (`needs_approval`): no search finds it until that answer ("A held note",
below). Add a note takes a link or a file the same way, fetched when it is saved. Its tab Where always offers My notebook
to whoever may write: the first note saved in it makes it, and a note that asks to be shared wider says so and who decides.
A capture that cannot be done ends `:failed` with its sentence in `failure`, and its input is
cleared; one that failed before its source found a title is named by what the person gave: a
link's address as the sources list writes it (`Capture.address/2`), a file's name (read as the
person), a text's first line. The page shows the sentence under Capture until the next Save, a
refused one included (the form is mounted with gervaz's `notify_failed`). While a capture of the
person's runs or asks where it belongs, a Save on the page starts nothing, pressed or sent with
Enter: the form refuses it on the server (`Page.CaptureForm.Save`, one read of
`Capture.current/2`), keeps what was typed, and a toast says why ("Pick where it belongs first.").
Once that capture is placed or cancelled, another of the person's still asking (a bot's) is read
and asks next.
After a Save the form starts over on the kind the person picked (Pasted text, File, Chat
message), its box emptied: the page passes the last Save's `source` as the form's defaults.

A link is trimmed first; one with a space inside it is refused with "A link cannot have spaces
in it." A link is fetched once through the core's `MishkaCmsCore.Runtime.SafeFetch` (https only, the
address pinned, no address inside the network, at most 5 MB in 15 seconds, text, HTML or PDF): it
follows at most three redirects and checks every hop as the first, rather than refusing every
redirect, since most public pages answer one (FRICTION, 2026-12-20). The same check runs when a
link, a feed or a crawl is added, so an address inside a private network (the name resolved too)
is refused then with "The address points inside a private network.", and again at each fetch. A
link that answers an RSS or Atom feed (read by `Source.Feed.parse/1`, from the one request) keeps
nothing and says to add it under Sources that capture by themselves. A
link that a note the person reads keeps already is said with that note, Open it and Keep another
copy (`Capture.kept_link/4`; Add a note's `again`), never kept twice in silence. A file is read from
the site's media library through the core's storage, up to 20 MB; a person who may add media
files may upload a new one in Capture, File, through the core Media `:upload` action, and the
capture reads it.

A source that captures by itself (built, #238) is a `KnowledgeSource` row: a site to crawl, a
feed, a folder of the media library (a core `MediaCategory`) or a room of a chat, its memory, when it is read
(every hour, night at 03:00 or Monday, in the site's time zone) and at most how many notes a day.
Its job (`:run`, on `knowledge_capture`, a scheduler every 5 minutes on `automation`) runs it as
the person who added it: the source module's `entries/2` answers what it found, each with a key
(its address, its feed id, its file) and a hash of its text, and `Knowledge.Sources` sorts them
against what the source remembers (`KnowledgeSourceEntry`, one row a key): a new one becomes a
capture (`KnowledgeCapture :from_source`, the same six steps, placed at once in the source's
memory: a project's at once, a shared one through the note's share request to that very memory),
a changed one a new version of its note ("The page changed."), the same one nothing,
and one the site no longer has is marked gone, its note kept. Past the day's cap the rest waits
and the next run is the next day's start (`[:mishka_cms, :automation_knowledge, :source,
:capped]`); 20 captures of one source still running snooze it ten minutes (`:snoozed`). A run is
the capture span with `source_id`. Its captures are not the person's Captured today.
An address nobody answers (no such host, no connection, no answer in time, a 5xx, `MishkaAutomation.Knowledge.Source.Away`) is
read again after 10 minutes, then 30, then 60, then at the source's next time; the row says when. A plugin source asks for
it with `{:away, sentence}`. A page in the middle of a crawl that nobody answers for is not gone.
A source that fills a personal memory is its owner's alone: its name, its address and what it
remembers are read by nobody else, a master among them, and counted for nobody else.

A crawl fetches each page through `SafeFetch` (https only, no address inside the network, 5 MB a
page), reads `robots.txt` per host (RFC 9309: our group or `*`, the longest rule wins,
`Crawl-delay` up to 10 s; a 4xx allows everything, with a 5xx or no answer nothing is read and the source says that the
file could not be read), waits at least a
second between two pages of a host, honours `noindex`/`nofollow`, stays on its site unless the
source allows others, and stops at 500 pages or 50 MB; what it leaves out is told by
`[:mishka_cms, :automation_knowledge, :source, :refused]` (`reason: :robots | :other_site |
:noindex`). A feed is RSS or Atom read with `:xmerl_sax_parser`, a feed that declares entities
refused, at most 200 entries. A folder reads up to 1000 files of the formats `file` takes, and a
file with another size or time is changed. A plugin source captures by itself by adding
`entries/2` (and `check_source/1` for its form) to its module.

### A chat room

"A chat room" (`Source.ChatRoom`, #46) keeps what people write in one group or channel where a team or a bot lives, in a
memory of a project or of the site, never in a personal one. It is off until a person adds it.

| What is kept | A note is |
|---|---|
| Messages marked with "keep" (default) | `@bot keep: the shop is closed on Friday`, or the message a "keep" answers. The bot says that it keeps it, or that it did not hear that message |
| Every link someone posts | the page behind each `https://` link, read as a link you add yourself |
| Every message the bot hears | each message. Which ones it hears is set where the chat is connected |

- **The room is told first.** The bot writes what is kept, for which site, and how to have it deleted. Nothing written before
  that is kept, and nothing at all while the message does not arrive. Another choice is told again.
- **From people who linked their account**, or from everybody. In an open room the second lets a stranger write into what
  your site finds.
- A note names the platform and the room, never who wrote it. "Forget me" deletes the notes of what somebody wrote. A page
  behind a link they posted stays.
- Commands, link codes and what other bots write are never kept.

### Parsing

A parser answers `%{title, language, blocks}`: an ordered list of blocks (`heading` with its
level, `paragraph`, `list`, `table`, `code`), so the chunker can cut on structure. Built in: plain
text, Markdown (through MDEx, CommonMark with GitHub's tables, by its native or its pure Elixir parser,
`MishkaAutomation.Markdown`, ADR 0101), HTML (through `lazy_html`, with navigation, scripts and styles dropped; a page's size, nesting and attributes are limited, `MishkaAutomation.Html`), CSV (through `nimble_csv`, a
table block per sheet, the header kept with every group of rows) and PDF (through Poppler's
`pdftotext` when the server has it; without it the file is kept, the capture says "PDF reading is
not set up on this server." with what to install, and Settings, Knowledge, "Reading files" shows
PDF as Off; the install note is in the README). A spreadsheet or another format is a parser plugin keyed by media type.

- **Marks stay as they are typed** (`**14 days**`, a link with its address), so a search finds both. A
  backslash that keeps a line's first mark from being read is left out (`1986\. A good year`).
- **What Capture writes is read back the same** (`Capture.markdown/1`, a property test): a text that
  begins like a list or a heading gets that backslash.
- **The items of a list inside an item** stand in the same list; code, a table or a heading of an item
  is a block of its own. A parser that walks a tree uses `Parser.grouped/1` for it.
- **A text over 5 MB**, or one the library needs more than 5 seconds or 100 MB for, is read as plain
  text: its words are found, its structure is not.
- **When a parser reads better than before**, nothing has to be indexed again: a note keeps its
  pieces until it changes, and then only the pieces that differ are written and embedded.

### Cleaning (built, #432)

What is captured is read by a model later, so what says nothing is left out before the note is kept (the capture's step Clean),
in code and with no model. A text a person typed, a chat message and what was said in a recording stay as they are.

- **The clean text first.** A page that its site offers as Markdown is read from there (`Knowledge.Source.Offered`): the site
  answers it to a request that asks for it, names it in the page's head, or lists it in the `llms.txt` beside the page, as ExDoc's
  docs do. A crawl reads the pages of that list. The note keeps the address of the page a person opens.
- **Cleaners** (`Knowledge.Cleaner`, a plugin kind), one after the other until none finds anything more:
  - `broken`: text that was decoded wrong is set right, a line that stands twice is kept once, empty items go, and the lines of a
    PDF that were cut in two are joined;
  - `frame_words`: "Skip to content", "Copy Markdown", cookie, share and subscribe lines, in five languages;
  - `every_page`: what stands on more than half of a source's pages (four or more) is its frame, whatever it says. It is counted,
    so it works in every language, and a heading is never frame;
  - `licence`: a comment or a line that only says who holds the copyright.
- **Code and tables are never changed.** A cleaner that fails, changes one or gives no reason changes nothing, and the step
  names it.
- **Nothing is lost in silence.** The note's version keeps each block that was left out with its reason (`left_out`, at most 300
  blocks and 100 KB), and the step says how many and why.
- **Is it worth keeping?** (`Knowledge.Worth`) An error page that answers 200, a sign-in page, a list of links only and a page with
  next to no words: a source leaves it out and counts it with its reason (`last_run`, `left_out`), and of one a person captures the
  question "Where does it belong?" says so.
- **Does it stand here already?** (`Knowledge.Alike`) Of a page a person captures, the notes its words find are compared with it, as
  far as that person may read them. One that is the same for 70% or more is named, and the person keeps both, puts the new text
  in the other note as a new version, or skips it.
- **The same words once in a memory.** A piece has in `same` the hash of its heading path and its own words, without the overlap. A
  second note of the memory with the same piece and the same readers keeps none of its own: its item's id stands in the first one's `also`. When the
  first note is edited, moved, old or archived, the others are indexed again and keep the piece themselves. Only notes share,
  never the records of a linked memory, since each of those has its own readers. A hit names the other notes in `also`, each
  only for a reader who may read it.
- **The day it bears.** A version and an item keep `dated_on`: the date a page or a feed's entry bears, the day a chat message was
  said. Search hands it on with the passage. "Yesterday", "today" and "tomorrow" in a pasted message have their date beside them;
  a message with code or a link has the day under it instead.
- **An old memory too.** "Clean what is here" in a memory's window (`Knowledge.Tidy`) says first how many of its captured notes
  change, why, and shows a few. Then a job does it as that person, with their rights on each note: a note that loses something gets
  a new version, and all of them are cut into pieces again. "Undo" puts the version before it back for each note nobody changed
  since. Typed notes and chat messages are not read. Its span is `[:mishka_cms, :automation_knowledge, :tidy]`.
- **It is still text from outside.** A page may hold words meant for a model. Cleaning does not look for them, and what is captured
  stays marked as data (ADR 0100).

### A recording (built, #316)

A voice note, a call or a meeting kept in Capture is written out to text first, so its note is found
by the words that were said. The AI part's parser `recording` (`AI.Parser.Recording`, added on
`"knowledge:parsers"` by `AI.Hooks.KnowledgeParsers`, priority 90) reads mp3, m4a, mp4, wav, webm
and ogg, from a file of the media library up to 20 MB (a video is read for its sound).

- **The model is the site's choice.** "Model for voice notes" in Settings, Knowledge
  (`Knowledge.VoiceModel`, `Knowledge.Page.VoiceForm`) works as the reranker's part does: off until a
  person picks a provider and a model of it (`c:AI.Provider.transcribes/1`: OpenAI, Groq and
  OpenRouter by their lists, any other OpenAI-compatible address or an own server by the models the
  site added to it, but those that chat, or by any id), then Turn it on, and Turn off. It is kept under `automation.knowledge.voice_model`, read from memory.
- **With none it is refused:** "Set a model for voice notes in Settings, Knowledge, to keep a
  recording." It is never read as a text, and nothing is sent. One over the model's size (25 MB at
  OpenAI and Groq) is refused with that limit; it is not cut in pieces.
- **What a minute costs is typed.** The price list (`llm_db`) has no price of speech: none for
  OpenAI's models, and a number without a unit for Groq's. The form asks for "Price for 1 minute"
  and says what ten minutes cost before it is turned on. Left empty the calls read "no price", except
  on an own server, which costs nothing.
- **What a call costs** goes the way of every call of Knowledge ("What it costs" below), with the job
  `knowledge.transcribe`: the budget gate holds the recording's length (read from the file,
  `AI.Recording`) at that price, and the usage row keeps the `seconds` the provider billed, else the
  file's own.
- **The step says it:** "Written out, 12 minutes". A refusal, a slow down, a budget with no room, or
  an answer with no words ends the capture with its sentence and makes no note; the recording stays
  in the media library.
- **What was said is only data.** The text goes through the same private check as any other (a phone
  number that was said waits for a person), and it instructs no model.
- **Who may ask:** a capture a person starts. "Add a note", which waits for its answer, sends a person
  to Capture, and a followed folder leaves recordings alone, since each one costs. Another part keeps
  one with `Capture.start("file", %{media_id: id}, person)`, or reads its text alone with
  `Capture.read/3` and `write_out:` in its context.

Capture's upload takes the recordings that the CMS's media library takes: mp3, m4a, wav and ogg
beside mp4 and webm. What the name and the size of a new file say already is said on Save, before the
library stores it (`Knowledge.Source.File.takes/3`): a recording with no model, one over the model's
size, a PDF on a server that reads none. The file is then read once (`Knowledge.Source.File.readable/2`),
so a PDF that cannot be read, or one with no text, is refused there too; a recording is not tried,
since that costs. A refused file is not left behind. "Add a note" picks a file of the library, and
"Upload it with Capture" leads a person who may add files to Capture's upload.

### Chunking

Default `structure`: cut at headings first, then paragraphs, then sentences, to a target of 300
tokens with 30 tokens of overlap between neighbours of one section, never above 512, and a table
or a code block is never cut in the middle of a row or a line. A piece under 15 tokens (about 60 letters, "(since 1.15.0)")
says nothing alone: it joins the one after it under the same heading, or the one before (`least`). Each piece keeps its heading path
("Billing > Refunds"), which is put in front of the text that is indexed and embedded, so a piece
that says "it takes 14 days" is still found by "refund".

Why these numbers:

- Chroma's chunking study (Smith and Troynikov, July 2024) measured recall, precision and IoU for
  common strategies: recursive splitting at 200 to 400 tokens was "consistently high-performing",
  less overlap gave better IoU, and the widespread 800 tokens with 400 overlap had the worst
  precision with below-average recall. So pieces are small and overlap is small.
- The Knowledge board already says "pieces of about 300 tokens with a little overlap".
- Anthropic's contextual retrieval write-up (September 2024) found that putting a piece's context
  in front of it cut failed retrievals by 35% (embeddings) and 49% (embeddings and BM25), and 67%
  with a reranker. The heading path is the free part of that; a model-written context per piece
  is an enricher plugin, not the default.

Tokens are estimated from characters and words (a setting of the chunker), since every embedding
model takes far more than 512 tokens and an exact tokenizer per model would be a dependency for
no gain. `fixed` cuts by size only, for text with no structure. Sizes are settings of the chunker
per memory, with these defaults.

### Enriching

An enricher adds facts to an item before it is saved: the summary, the tags, the language, and
whether it looks private. With no model: `lead_summary` keeps the first sentences, `language`
reads the site's and the text's script, `private_shapes` holds back a text with a key, a phone
number or an email address in its title, its headings or its text (the hub's
`"agent:secret_shapes"` list and two patterns; an address on a domain kept for examples, such as
`ada@example.com` or `noreply@localhost.test`, is not one; the index settings' `hold:` names which
shapes hold, all three by default), and the tags are the person's own. The capture steps on the board (Fetch, Summarize, Tag, Embed, Ask where it belongs) light up
with a model or without one, and each says what it did.

**A captured note and the site's model (built, #312).** When the site has a model for the job
`fast_cheap` (or `default`), the AI part's enricher (`AI.Enricher.CapturedNote`, added on
`"knowledge:enrichers"` by `AI.Hooks.KnowledgeEnrichers`, priority 90, so after every other one)
asks it one question: a summary of one or two sentences that say what the note answers and at most five tags, in the note's own
language. Knowledge names no model: with no key, or with that hook stopped, a capture reads as
before.

- **One question a captured note.** The enricher works only while a note is captured
  (`via: :capture` in the context). A linked record, a note written by hand and everything indexed
  again ask nothing, so an update never pays for the notes a site already has. A capture whose job
  stopped after it asked does not ask again. An answer of the wrong shape is asked for once more
  inside that question.
- **What is sent:** the first 6,000 letters, between fences, as data. Never a text that looks
  private (a key, a phone number, an email address, in the text, a heading or the title), whatever
  `hold:` says and whatever the person chose.
- **What is kept of it:** nothing but the note and the usage row. The question is a private one
  (`docs/ai.md`, "A private question"), so no run shows a colleague the words of a note that waits
  in one person's notebook.
- **What it costs:** a small call on the cheap job, in the site's budget and the person's. A source
  that captures by itself is bounded by its notes a day, and uses only the keys for runs that start
  by themselves.
- **When there is no answer** (a spent budget, a refusal, a failure, more than 30 seconds) the first
  lines stay and the capture goes on.

| The step says | When |
|---|---|
| Summary by the model · Tagged by the model: returns, supplier | the model answered |
| No tags found by the model | it answered with no tag that holds the rule (letters, digits and dashes, 2 to 30 long) |
| First lines kept, no model is set | the site has no model, or the AI part is off |
| First lines kept: the site's budget of the month is spent. | a budget held the question; the provider was not asked |
| First lines kept: it looks private, so no model was asked | the text looks private |
| First lines kept: the model took too long | no answer in time; one that comes late is still counted |

The capture's steps keep the model that answered and what it cost, and the note's page says it under
About it, "Written by": "Summary and tags by claude-haiku, $0.0002", or "no price" where none is
known. Who may not read usage sees the model alone; a note edited since says so.

### Embedding

An embedder answers its models and embeds a batch:

```elixir
defmodule MyExtension.Knowledge.Embedder do
  use MishkaAutomation.Knowledge.Embedder,
    key: "my_extension.embedder",
    label: "My embedding service",
    summary: "Embeds text on our own server.",
    settings: MyExtension.Knowledge.Embedder.Settings

  @impl true
  def models(_context), do: [%{id: "small-v2", dimensions: 768, max_batch: 64, max_tokens: 512}]

  @impl true
  def embed(texts, %{model: model, purpose: purpose}, context), do: {:ok, %{vectors: …, tokens: …, cost: …}}
end
```

`purpose` is `:document` or `:query`, since several providers embed the two differently.

As built (#236). `MishkaAutomation.Knowledge.Embedder` is the contract; `embed/6` there calls an
embedder inside the span `[:mishka_cms, :automation_knowledge, :embed]` and checks its answer (a
vector per text, one size, the space's size), so a broken plugin is a sentence under the space and
a `[:plugin, :dropped]` moment, never a bad row. An embedder's `models/1` and `model/2` are handed
the site and the settings (`%{site_id:, settings:}`), and `model/2` may answer a sentence.

The built-in `req_llm` (`MishkaAutomation.Knowledge.Embedder.ReqLlm`) works on one of the site's
**model providers** (#271, [ai.md](ai.md)). Its setting is the provider's slug:

```elixir
%{embedder: "req_llm", model: "text-embedding-3-small", settings: %{"provider" => "openai"}}
```

- **Which providers.** A provider plugin says what embeds (`embeds/1`) and what reranks
  (`reranks/1`) on its row, from `llm_db` with the size and the price per million tokens. OpenAI and
  Google embed; a model on your server embeds with any id its server knows; another provider embeds
  with any id on the OpenAI wire, and on the Anthropic one when its service has an OpenAI address on
  the same host (the next point). Anthropic has no embeddings.
  `offers/1` lists the site's providers that can, with two queries: one that is off, not connected
  or with no key for work that starts by itself is left out.
- **Where it embeds** (`AI.Provider.embeds_at/1`). At the provider's own address, unless the row names
  another one ("Address for search by meaning" under More in its key window, `embeds_url`), or it is
  on the Anthropic wire and `llm_db` lists an OpenAI address of the same service on the same host:
  OpenCode Go works with nothing set. The address is always on the host of the provider's own
  (scheme, host and port): another one is refused when the row is saved, the rule that signs every
  call refuses it again, and no redirect is followed, so a key goes only to the host it was given for.
- **Its own list.** A provider that takes any id and names no model here is asked for its list
  (`GET /models` where it embeds, `AI.OnProvider.listed/2`, the embedder's optional `listed/2`) when Settings, Knowledge opens: in the
  background, one try, five seconds at most. The list is not kept. The models that embed are offered,
  and the picked one's price and context are kept in the space's settings (`price_in`, `context`).
  A model whose own vectors are larger than is kept (4,000 numbers; `qwen3-embedding-8b` has 4,096) is
  asked for 3,072, the largest size with an index (`dimensions`, `KnowledgeVector.asked_size/1`); one
  that answers a larger one all the same fails with a sentence that says so.
  When it cannot be read, the exact id of a model is typed.
- **The call** (`MishkaAutomation.AI.OnProvider`) goes to the provider's address, inside its
  requests and tokens a minute, with its headers and its keys in order, each only to the host it was typed for: a refused key, or one over
  its limit, tells `[:mishka_cms, :automation_ai, :key_refused]` and the next is tried, the spare
  last. ReqLLM's own retries are off. The provider's own shorter `timeout` counts. A server with no
  key is called without one.
- **What goes wrong** is a sentence: the provider is gone, off or without a key, or lacks the model;
  the last refused key; anything else fails the batch and the job retries. A 429, 503, 529 or the
  provider's own limit snoozes the batch. A space whose settings name no provider (as rows did
  before #271) opens in Settings, says so and is picked again there; search goes on by words.
- **The price** is the site's own row of the model when it has one, else `llm_db`'s, else what the
  provider's own list said when it was picked, 0 on a free provider, and unknown otherwise.
- **In use.** A provider or a model that a live or building space, the site's reranker or its model
  for voice notes works with is not removed, and the refusal names it (`Validations.KnowledgeUnused`).
- **What it costs** (#294) is counted as a chat call's is, next.

Google gets the purpose as its `task_type`.

**What it costs** (#294). An embed batch, a question's embed and a rerank go through the one door of
a model call (`AI.OnProvider.call/4` on `AI.Call.checked/4`): the `"automation:ai:before_call"`
plugins, the budget gate with its holds, the provider's monthly cap, one usage row and
`"automation:ai:after_call"`.

| | A batch | A question | A rerank |
|---|---|---|---|
| Usage row's `job` (kind `:knowledge`) | `knowledge.embed` | `knowledge.query` | `knowledge.rerank` |
| Counts against | the site: a space is the whole site's, so it has no project | the site, and the person who searched; a run's also its workflow and project | as a question |
| No room, a cap reached, or a plugin stops it | the job waits | the search answers by its words | the hits keep their fused order |

- **A batch waits and never pays twice.** The gate is asked once a batch, not once a piece (12
  pieces: one check, `knowledge/spend_test.exs`). When it is held, the space keeps the sentence
  (`batch_held`, shown in Settings, Knowledge), every vector written so far stays, and the job
  looks again a minute later. Its usage row's key is the space and the ids of its pieces, so a
  batch that crashed after it was paid, and runs again, counts once.
- **A search never waits.** With no room, or with the provider down or slow (10 seconds at most), it
  answers by words, or in its first order, and its result's `said` says why: under Find by
  meaning, in the search step's output, in Lua's `found.said` and to an agent through the hub. A
  question embedded before is on the node and costs nothing.
- **An eval suite** never grades a search that had to do with less: its run fails with the
  sentence, and the space it would have let go live waits for the next one.
- **A price nobody knows** counts zero and reads "no price", as a chat call's does. The tokens are
  the provider's own count, or an estimate when it counts none (Google, Cohere).
- **Spend and usage.** The month by kind, By model and the Overview's Fuel show Knowledge on its own
  line; a provider's tile counts it, since its cap does.
- **A recording** is counted by its seconds, as "A recording" above says.
- **An embedder or a reranker of an extension** pays for itself unless it calls
  `AI.OnProvider.call/4`, which gives it all of this.

**Spaces.** A space (`MishkaAutomation.KnowledgeSpace`) is one model with its settings on one
site. A site's first space is live at once and fills while search uses what is embedded ("99.6%
embedded" is a live space still filling); a start while one is live builds beside it, and a start
while one builds retires that one. One space per site, not per memory: the memory form's "Model
for embeddings" names the site's model and cannot be changed; "a smaller one" for one memory
waits for per-memory spaces (TODO.md).

**The embed job** (`MishkaAutomation.Knowledge.Embedding`, queue `knowledge_embed`, limit 3) runs
one at a time for a space: it takes the space's turn (a lock of the node set, gone with its process),
then asks for the vectors with no transaction open, then writes in the space's locked row the pieces
that are still there. A batch is the next (64, or less when the model takes fewer) of the site's
pieces with no vector in the space, by id, from five minutes before its cursor so a late index
commit is caught; it embeds `title > heading path` and the text, inserts the vectors in one
statement and keeps `embedded`, `tokens`, `cost` and the cursor on the space. A full batch queues
the next one after it commits, so sites take turns. Each index job that wrote pieces wakes the
site's spaces (no query while the node keeps them, `Knowledge.Spaces`), and an hourly sweep repairs
a missed wake. An edit of one paragraph embeds one piece, since only new pieces have no vector.
A provider's failure is tried five times with a growing wait. An embedder that cannot be asked (none
installed, no provider picked, the model not offered) is looked at once a wake and not tried again.
Either is kept on the space (`failure`) for Settings, and the log has one warning when it begins and one
line when the space embeds again.

**A change of model.** When a building space finds no piece left, `"knowledge:space:before_swap"`
may hold it (a sentence kept as `held`, the sweep asks again); else one update of both rows makes
it live and retires the old one, every node forgets the old one, and the old vectors are deleted
by its `:purge` job two minutes later, so a search that took the old space a moment before still
reads them. Search answers from the old space until the swap and from the new one after, with no
moment of no space (`embedding_test.exs`). Before a swap the suite runs on the new space and holds it when it falls under its bar (#242).

**For a page.** `Embedding.status/1` (mode, pieces, and the live and building spaces with their
share embedded and waiting), `Embedding.estimate/4` (pieces, tokens and cost from the price before
a person confirms, about and at most, the titles and headings a piece is sent with counted; whether the size has an index) and `Embedding.piece_states/2` (`:embedded`,
`:waiting` or `:words` a piece).

**Settings, Knowledge** (`MishkaAutomationWeb.Settings.Knowledge`, the part the built-in drawer's
Open its settings opens; no board draws it, so it takes the Settings parts' look). Model for
embeddings: the live space (embedder, share embedded, what Knowledge spent this
month as Trust > Budgets > By model counts it, the last failure)
and the one building beside it (its share, why a plugin holds it), each with Turn off or Stop
building after a question; the form `Knowledge.Page.EmbeddingForm` (an installed embedder, one of
the site's model providers that can embed, or why there is none, with a link to the page of each
connected one, then one of its models, searched or typed by its id) answers `estimate/4` without keeping anything, and
Start asks first, then runs `KnowledgeSpace :start` (`:master_start` for a master of no site). The
page follows `Topics.knowledge_spaces/1`, so the share moves batch by batch. Reranker:
`Knowledge.Page.RerankerForm` keeps the pick through `Reranker.pick/3`, Turn off is `off/2`; each
runs the eval suite again. Model for voice notes is the same part with `Knowledge.Page.VoiceForm`
("A recording" above). Only a person with Automation's settings may price, start or pick
(`settings_knowledge_test.exs`). A note's pieces are a gervaz table
(`Fragments.KnowledgePieceAdmin`) showing each piece done, embedding or full text, live; the
drawer counts what waits and the size of the text and vectors (`Knowledge.Numbers.size/3`).

### The store: what the built-in system keeps

| Row | Holds | Notes |
|---|---|---|
| `KnowledgeMemory` | name, kind, system, project or owner, writers, keep time, embedder choice | three are made for a site: Site memory, a memory per project, a notebook per person on first use |
| `KnowledgeNote`, `KnowledgeNoteVersion` | the note and every version | an edit adds a version; the older one is marked old and stays readable by the runs that read it. An edit names the version it opened (`opened_version`) and is refused when the note moved on since, so a stale tab never overwrites |
| `KnowledgeItem` | source, record, content hash, reach, state (`fresh`, `stale`, `indexing`, `failed`, `gone`, `skipped`), the times | one per note (its current version) or linked record, so an edit keeps the pieces it did not change |
| `KnowledgePiece` | text, heading path, place, tokens, hash, language, `tsvector`, and a copy of the site, memory, scope and reach | hash partitions by `site_id` |
| `KnowledgeSpace` | embedder, model, size, state (`building`, `live`, `retired`), progress, cost | one live per site, one more while a change builds |
| `KnowledgeVector` | piece, space, the vector | hash partitions by `site_id`; apart from pieces so a new space is built beside the old one and another system can replace only this |
| `KnowledgeSource` | a capturing source's settings, memory, day cap, switch, last run | |
| `KnowledgeShareRequest` | from, to, who asked, who decides, the answer, look-again date | a state machine |
| `KnowledgeSearch`, `KnowledgeRead`, `KnowledgeNoteDay` | the search log, what each run step read or was refused, a note's finds per day | the page's numbers and charts |

Vectors of several sizes live in one column, as pgvector's own FAQ shows: the column is `vector`
with no size, and each size has a partial expression index, declared once in the resource so
`mix ash.codegen` writes them:

```sql
CREATE INDEX knowledge_vectors_hnsw_1024 ON knowledge_vectors
  USING hnsw ((embedding::halfvec(1024)) halfvec_cosine_ops) WHERE dimensions = 1024;
```

Sizes with an index: 384, 512, 768, 1024, 1536 and 3072. They are indexed as `halfvec`, which
halves the index and lifts pgvector's 2,000 limit to 4,000, so a 3,072 model works. A model of
another size still works with an exact search, and Settings says so before it is picked.

A system of another kind (a vector database) answers the same four calls the board names: keep
pieces, search, read, forget. It is handed the reader's filter and must apply it before it ranks;
its contract test proves that with two sites and two scopes.

As built (#243): `MishkaAutomation.Knowledge.System` is the contract, with `keep/2` (an item's
pieces, by hash), `search/2` (`words`, `question`, `vector`, a `System.Filter` and `limit`),
`read/2` and `forget/2`. Read and forget take item ids, not piece ids, since the board reads one
note and forgets one note, and an item is what Knowledge tracks. The built-in Postgres system
moved behind it (`System.Postgres`, the hash-diff write and the arms of search) with no change of
behavior or of query count; a store a plugin adds on `"automation:memory"` is picked in the memory
form, and a memory that holds notes keeps its system. Knowledge never trusts a store: each piece
it answers is checked against the same filter as data (`Filter.match?/2`), then the candidates'
items are read as the reader (fresh, in that memory), one query; what fails is dropped and told
(`Parser.dropped/2`). A note that moves or is shared into a memory of another system is
forgotten in the old store and indexed again in the new one. A store keeps its own vectors:
Knowledge hands it the question's vector of the site's live space and does not embed its pieces.
`Test.KnowledgeSystemCase` runs Knowledge's search suite (two sites, projects, the ladder,
personal, archived, not fresh, the step's memories, the filter before the limit, an edit) on any
system; the built-in one and a test-only reference store (`test/support`) both pass it.

## Search

One door, `MishkaAutomation.Knowledge.search/3`, as `Hub.Call.run/3` is for tools: the page, the
step, the MCP tool and Lua all call it, so one place holds the rules, the log and the telemetry.

1. **The reader.** The person, the site, and what a run adds. A master names one site; a search
   never ranks across sites.
2. **The filter, before ranking.** The memories the reader may read (one cached read), narrowed
   to the ones the step or the workflow picked; the scopes from the step out to the widest one
   allowed; pieces of fresh items only (an item that is `gone`, `stale`, `failed` or `skipped`
   is never searched, even when a piece of it is still on disk); and reach tags that overlap the reader's. For notes this is the
   Ash policy of the piece itself, which Ash runs as a SQL filter, so the filter is the rule and
   not a copy of it.
3. **Two arms.** `words`: `ts_rank_cd` over a weighted `tsvector` (title and heading path above
   the body) in the piece's language, with the question's words joined by OR, since a question
   like "how do we serve many sites from one install" matches nothing when every word must be
   there; a quoted phrase stays a phrase. `meaning`: cosine distance in the site's live space,
   when one exists. Each arm answers its best 50 piece ids (the site's "Pieces each Knowledge search
   arm answers", 50 to 200).
4. **Fusion.** Weighted reciprocal rank fusion (Cormack, Clarke and Büttcher, 2009; `k = 60`,
   the standard, so a place matters less than how strong the piece is): a piece scores
   `weight × strength / (60 + place)` in each arm and the sums are ranked. As built (#236,
   ranking on the owner's Gemini space): plain RRF put a long article first for "how long do I
   have to get my money back", because "get" was in its title and the words arm placed it first;
   a first place in either arm counted the same, so the shown score (rank against the best rank)
   was 1.00 or 0.9x for every hit and the shares near 50/50. Now:
   - **Words strength** is coverage: the part of the question's words (stemmed in the piece's
     config, stop words out) the piece holds, one lookup a word whose query is a constant of the
     plan. The arm ranks by `ts_rank_cd × coverage²`, so one common word of four ranks at a
     sixteenth: the cheaper `ts_rank × coverage²` picks four times the arm's limit from every
     match, and `ts_rank_cd × coverage²` orders those (#248; the same best 50 in the same order
     on 79 of 80 measured questions, `Retriever.Words`).
   - **Meaning strength** is closeness against the question's background: `(similarity -
     background) / (1 - background) × 2.5`, at most 1, the background being the question's cosine
     to the space's centre (the mean of up to 2,000 of its vectors made of length one, kept an
     hour on the node): the mean of its similarities to every piece, one dot product. In a
     space of fewer than 20 vectors the answer itself would be a fifth of that mean, so there the
     background is 0 and the question says only what is its own: the mean of eight everyday
     sentences' vectors, embedded once a node after its first question (`Knowledge.Spaces.plain/1`),
     is taken out of it before the pieces are ranked. A model's
     own scale (Gemini puts an unrelated piece at 0.55, a good one at 0.72) drops out. A piece
     under the site's "Closest a meaning hit must be" (35% unless set) is not a hit.
   - **Weights**: meaning 1, words the site's "How much exact words count" (50%
     unless set), three times as much when the question names something exactly (a quote, a
     code like `k241` or `refund-rules`, a number).
   - **The title** weighs up to a tenth more: the part of the question's words the title holds, in
     the words arm's order and in the fused sum, so a note named what was asked comes before a
     narrower one that only says those words.
   - **Share** is each kind's part of the fused sum, so a hit only meaning found is 100/0.
   - **Score** is how well the hit answers, 0 to 1: each arm's strength times its weight
     against the largest, joined as `1 - (1 - a)(1 - b)`. On the Gemini space a note that
     answers the question shows 0.8 to 1, a note on another topic 0.2 to 0.45 or nothing.
     A hit only the words arm found shows how many of the question's words it holds instead ("2 of
     3 words", `found` in the hit): with no meaning asked, every note that holds them all would show
     1.00.
   - **Weak match**: a hit with a score under 0.5 (a note on another topic, by the numbers above), or
     one only the words arm found whose best piece holds under a third of the question's words, is
     `weak: true` and labelled "weak match" on Find a note. It keeps its
     place and is never dropped; a question that names something exactly has no weak hit, since
     its one matching code is the answer. The live 30-case suite ranked the same before and
     after.
   With one kind of arm only (no embedder) the weights are left aside.
5. **Narrow first.** A piece of a narrower scope gets a small bonus, so the step's own notes come
   before the site's when they are as good. "Looked in" counts the hits per scope from the same
   query.
6. **Verify** (built, #239). For the best candidates of linked sources, one read per source resource asks the
   source, as the reader, which records it may read (`Ash.read` on the source's own read action
   with `authorize?: true`). What does not come back is dropped, written as "Not allowed" in the
   run's reads, and counted in `[:hit, :refused]`. If that leaves too few, the next candidates
   are taken, three rounds at most.
7. **Rerank**, when the site picked a reranker: the best 30 go to it and its order wins. As
   built (#243): off by default; `Reranker.pick/3` keeps the plugin and its model in the site's
   settings (`automation.knowledge.reranker`), read from memory with no query. Only the best 30
   verified hits the reader may read are handed over, the limit is taken after, and a failed or
   malformed answer keeps the fused order (`:rerank` span, `outcome: :failed`, and the result's `said`). Built in:
   `Reranker.ReqLlm` through `ReqLLM.rerank/2` on a model provider of the site at Cohere's address
   (`https://api.cohere.ai/compatibility/v1`), called as an embed is (#271). An eval run
   with a reranker keeps the same numbers without it (the `knowledge.ranks` report) and the run drawer
   shows them side by side. `search(…, rerank: false)` skips it.
8. **Hits.** Pieces of one item are folded into one hit with its best passages, and each hit
   carries a citation: the title, the source, the address or the note, the version, the piece's
   place and the passage, its first 300 letters. `search(…, passage: Search.whole_piece())` hands
   on the whole piece there, as the Search Knowledge step does: a later step answers from it.

With no embedder the same door runs the `words` arm alone and says `mode: "words"`; nothing else
changes for a caller. A search costs five queries and, in hybrid mode, one embedding of the
question (asked for before the arms' transaction, and kept in a small per-node cache by space and
text; the first ask adds twelve queries: its provider, the gate, the key and the usage row). As built (#236): the `meaning` arm is
two more queries (seven in all on a page): the vectors of the live space ranked by cosine distance
as narrow rows, filtered by the reader's filter moved onto each vector's piece and naming the site
so one partition is read, then those pieces read by id through the same filter as the reader; the
fusion is weighted RRF with k = 60 (above), and each hit carries its two shares (`share.words`,
`share.meaning`) and its score.
On 10,000 embedded pieces of size 384 a hybrid search answers in about 45 ms on a laptop
(`search_bench_test.exs`). As built (#232): the reader's
memories are read once when the reader is made; the `words` arm is two queries, the ranked ids,
then those pieces read by id through the same filter, and a third for the "Looked in" counts
per scope when the question matches more pieces than the arm answers (#245: a window over every
match spilled to disk on 200,000 pieces; below the limit the counts come from the ranked rows); then
the hits' items, the log row and one upsert of the notes' finds of the day, and for a run one
insert of what the step read. A search of 10,000 pieces answers in about 20 to 30 ms on the
owner's Mac (`search_bench_test.exs`).

What search keeps: `KnowledgeSearch` (when, who, through what, how many hits and dropped,
"Looked in"; the question itself for 30 days unless the app env names another, then the
`:forget` trigger clears it), `KnowledgeRead` (what a run's step read, with a copy of the title,
scope and version, so the run still shows it after the note goes old) and `KnowledgeNoteDay`
(each note's finds per day). A person reads their own searches; a master and a holder of all of
Automation read the site's, and a run's reads unless the note was personal. In a run nobody reads
the searches a person made themselves, only those that runs made.

`Knowledge.ask/3` is search with its best passages as numbered sources. It asks no model and its
`answer` is nil. A written answer has two places:

- **In a workflow**, the step Answer from notes (`ai.answer`, #313, [ai.md](ai.md)) writes it from
  the hits of a Search Knowledge step, so its cost counts for the run, its workflow and its project.
  Every sentence names its source's number; a number that is no source is removed before anybody
  sees it (`MishkaAutomation.Knowledge.Answer`), and with nothing left it says there is no answer.
- **On the hub**, the agent that called `knowledge.ask` writes it from the sources itself.

## Permissions

The rule: a reader never gets a piece of a record they may not read, and the filter runs before
anything is ranked.

Each fence, its answer and the test that holds it: `docs/knowledge-security-review.md` (#246).

- **Site.** Every row carries `site_id` (attribute multitenancy) and the piece and vector tables
  are partitioned by it, so a query touches one partition.
- **Memory and scope.** A shared memory is read by the site's workflows, bots and people; a
  project memory by that project's; a personal one by its owner alone, through their own
  searches (the page, their own agent key, their own Lua outside a run). A run and an eval suite
  read no personal note, not even their own person's (ADR 0037, point 11). The records' own read
  policies say so, so a list, a count, a filter through a relation and an `include` answer the same;
  a run keeps no personal note either.
  Inside a memory a note is of the site, the project, a workflow, a run, a step or one person.
  These are the piece's own policies.
- **Linked records.** Two steps. *Before ranking*: reach tags. A source says which tags a record
  carries (`public`, `permission:<name>`, `user:<id>`), the reader's tags are built once per
  search from the permissions they hold, and the overlap is one indexed array check. *After
  ranking*: the source's own read action, as the reader. The tags keep it fast and keep the first
  results from being emptied by a late filter; the read is the guarantee, since a policy can say
  more than a tag can, and a tag can be out of date for a moment.
- **Writing.** Who may add notes to a memory is the memory's own list of project roles. A note
  for the whole site, or a note an agent wrote where the memory says "a note from a bot waits for
  a person", is kept narrow and opens a share request. A person approves it, narrower than asked
  if they wish, never wider.
- **A master** reads and manages through the `master_` twin of each action and names a site
  (ADR 0027).
- **An agent over the hub** is the person it acts for, with the hub's rules on top (ADR 0023): a
  read-only key cannot save a note.

The test kit proves the rule by property: for generated memories, scopes, sources and readers,
every hit of a search is a record the reader can read through the resource itself.

## Freshness

- **A note**: saving a version queues its item. The index job is idempotent by content hash: a
  piece whose hash did not change keeps its row and its vector, so an edit of one paragraph embeds
  one piece.
- **A linked record** (built, #239): the core fires `"<app>:<resource>:after_save"` and
  `after_<destroy>` for a resource with its notifier. A site with a linked memory listens on them
  through the CMS event trigger's own taps (`Triggers.Taps`), under the key
  `"knowledge:<source key>"` beside the workflows' keys, so one runtime hook serves both; a heard
  event upserts the record's item (`KnowledgeItem :follow`) stale and queues its index job, which
  reads it again and marks it gone when the read no longer answers it. A delete fires
  `after_<destroy>` the same way, so Blog's and Document's deletes leave search at once. A sweep
  (`KnowledgeItem :sweep`, an AshOban scheduled action every 15 minutes, one job per site with a
  linked memory) repairs a missed event and serves a resource with no notifier (#245):
  - every 15 minutes it reads, through the source's read, only the records whose `updated` is at or
    after the memory's cursor (`swept_at`, when the last sweep began) less five minutes of overlap
    (a transaction that ended late, a clock a little behind), and the items of those records only;
    what is new or changed since its item was seen is followed;
  - every `full_sweep_hours` (24 by default, a field of the source) it reads every record's id
    and `updated` and every item of the memory, and follows the ones gone too: deleted with no
    event, or no longer answered by the read (`full_swept_at`);
  - a source with no `updated` is read in full by every sweep, as before, and the memory form's
    "Where the notes are kept" says so beside its name.

  The cursors' update is one statement that tells nobody and keeps the memory's `updated_at`.
  A record whose access changed with no write of its own (a lock it inherits) keeps its old reach
  tags until its next write, and the read as the reader still keeps it from anyone it does not
  open for. `sweep_test.exs` holds it on 10,000 entries: one edited, one deleted and one locked,
  each with its event missed, the 15-minute sweep reads 1 record (the edited one), the daily one
  9,999 and finds the deleted one gone, and the locked one never reaches a reader without the
  lock.
- **The core's pages** (`cms.pages`, built, #239) are declared by the core itself
  (`MishkaCmsCore.Runtime.KnowledgePages`), read through `Page :public_list`: the live pages at an
  address of their own, each only while its lock opens for the reader. Their text is the page's
  description and `Page :plain_text`, the words the template shows read by the editor's parser; a
  source's text may be a calculation, loaded with the record (`Source.record/3`). A page's write
  fires its `after_save`, so it is followed like any other record.
- **Document's pages** are those of the version each document shows a reader
  (`Section :public_list_shown`): when another version becomes the shown one, the old version's
  pages leave search at the next full sweep, since a version's write touches no page; Document
  declares `full_sweep_hours: 1` for that, and the read as the reader drops the old pages before
  it.
- **Archived, old, expired**: an old or archived note leaves search at once (its pieces are
  deleted in the note's own transaction and its item is `gone`; an edit makes them again). An
  index job that read its item before the note moved on locks the note row, sees it is no longer
  fresh and ends `gone`, deleting any piece it would have left (`Knowledge.Index`). The note
  stays readable with its versions on its own page (`KnowledgeNote :of_version`), and
  stays in the run records that read it. A note with an end date goes old by a
  trigger. An archived note is deleted with its pieces after 90 days.
- **What is stale** shows where the board already has its place: the Pieces number ("99.6%
  embedded"), the built-in system's drawer ("waiting to be embedded 164 pieces") and, added to
  that drawer, a table of the items that wait or failed, each with Try again and Skip the CMS's
  way (`MishkaCmsCore.Skip`). The design board gets this table first.

### Back-pressure

Four queues with their own limits: `knowledge_capture` (fetching), `knowledge_index` (parse and
cut), `knowledge_embed`, `knowledge_eval`. A capture by a person runs on `knowledge_index` (one at
a time per person, so it needs no queue of its own); `knowledge_capture` (2 at a time) runs the
sources that capture by themselves (built, #238), each run a set of captures on `knowledge_index`. An embed job takes one batch of one site and queues the
next while pieces wait, so sites take turns and one large import cannot starve the others. A
provider's "slow down" answer snoozes the job for the time the provider names. A source keeps at
most its day's cap and the rest waits for the next day. Search never waits on a queue: a piece not
yet embedded is still found by its words.

### A change of embedder model

Vectors of two models cannot be compared, so a change builds a new space beside the live one.
Search keeps using the old space until the new one is whole, the suite ran on it (see below) and
no plugin held the swap; then the new space goes live in one update and the old vectors are
deleted by a job. Settings shows the pieces, the tokens and the cost from `llm_db` before the
person confirms, and the progress after.

## Accuracy

A suite of cases for the part "Knowledge search", as the Evals boards define it (#43, #69): a
case is a question, the memory it asks, and the notes or records that must come back, graded by
the rule "the expected one is in the first three results". Each run keeps, for the whole suite and
per memory: passing cases, recall at 3 and at 10, and the mean reciprocal rank. A case that
passed and no longer does is "got worse".

It runs when a person presses Run, after a memory gained a set number of notes (the board's
"Knowledge search ran after 12 notes were added"), before a new space goes live, when a chunker
or search setting changes, and each night. Cases come from a person, from a source's plugin
(`"knowledge:eval:cases"`, so the documentation extension ships questions for its own pages) and
later from use. The suite is a row of the Evals page, and the Knowledge page's "Evals: n of m pass"
button reads the last run and opens it.

Only the rule grader is built here. The judge and verifier graders, the model table and the other
suites belong to Stage 9 (#25); this stage builds the suite, case, run and result rows in the
shape those issues give, so Stage 9 adds to them.

As built (#242, on the generic runner since #328): one suite per site, the row
`MishkaAutomation.EvalSuite` whose `subject` is `knowledge.search`, made the first time it is asked for
(`Evals.suite/2`); its cases (`EvalCase`), runs (`EvalRun`) and each case's result in a run
(`EvalResult`) belong to every suite, and no column of them is Knowledge's own. Knowledge comes in
through the door an extension uses ([evals-plugins.md](evals-plugins.md)), one module a slot under
`MishkaAutomation.Knowledge.Eval`:

| Slot | Key | What it does |
|---|---|---|
| Subject | `knowledge.search` | searches a question as the suite's reader (whoever first pressed Run it now, or the person Settings names) through `Knowledge.Search.run/3` with `log: false`, so it obeys the reader's permissions and adds nothing to the search log; with an embedder it searches with words alone too |
| Grader | `knowledge.found_within` | an expected note (`note_id`), linked record (`record_id`), item (`item_id`) or page (`title`, `address`, `slug`) is among the first 3 hits, or `within` |
| Report | `knowledge.ranks` | recall at 3 and at 10 and MRR, for the suite and per memory, beside words alone and without the reranker |
| Source | `knowledge.shipped` | the cases plugins ship on `"knowledge:eval:cases"`: kept by name with `origin: :plugin`, held back but not edited, gone when no longer shipped; a person's case with the same name wins |
| Gate | `knowledge.space` | a new embedding space goes live when its run reaches the bar; under it the space is held (`Embedding.hold/2`) with the sentence of its numbers |

The counts, the range to expect, what got worse or better and whether that is more than luck come
from the runner's own reports (`Evals.Numbers`, `Evals.Comparison`), in one sentence each
(`Evals.Sentences`). A question that cannot be asked (its memory is gone) has no result, which is
shown apart from a question that found nothing.

Runs go through AshOban on `knowledge_eval` (two at a time across sites, one at a time per suite).
An ask sets `asked_at` and the job starts after a debounce (`config :mishka_automation,
MishkaAutomation.Evals, debounce_seconds: 30`); asks while one waits fold into it. What asks: Run it
now (`hand`), `after_changes` new notes (`changes`, `Index.told/2` counts them), a new space
waiting to go live (`Embedding.swap/1` asks and waits, `space`), a model that just went live
(`model`), a change of the chunker, sizes or arms (`settings`, checked at boot), and each night at
the hour the site keeps on the Evals page (`night`, 02:00 unless changed), one suite after the
other. A run works in slices and goes on after a restart where it was; a person stops it
on the page. The span is `[:mishka_cms, :automation_knowledge, :eval]`.

The suite lives on Evals, under Autonomy levels (#253, #329): the list is `/automation/evals`, its
own page `/automation/evals/knowledge` (Cases, Runs and Settings, `Hooks.EvalSuitePage`). Evals has
a permission of its own and shows Knowledge's row and numbers only to a person who may read
Knowledge; who reads Knowledge opens the suite from the button without Evals' permission. The
Knowledge page keeps that button and nothing else: one read of the last run. `MishkaAutomation.Test.KnowledgeEval` gives an outside developer
`suite!/3`, `case!/3`, `run!/2`, `drain!/0`, `results/1` and `assert_case/3`. The dev seed keeps
its cases over its notes (`Dev.EvalSamples`), each named "A sample", and `dev_samples_test.exs` holds the place each of
them came at before the suite moved.

A live space whose model cannot be asked gives every question the hits of words alone, which would
say nothing about the search in use. So a run begins by asking whether it can (`Embedding.usable/1`)
and ends there when it cannot, with nothing tried: the page says "Not checked" with the reason and
the button that opens the model for embeddings (`remedy/1`). The tile Pieces and the built-in
system's drawer say the same of the space: "all embedded, stopped", or how many wait.

## MCP, Lua and workflows

Every action of every Knowledge resource is a hub tool or skipped with a reason (rule 28). Beside
them, hand-written tools keep the names the design uses, all through `Hub.Call.run/3`:

| Tool | Does | Default |
|---|---|---|
| `knowledge.search` | hits with citations, for the caller's person | runs alone |
| `knowledge.ask` | the best passages as numbered sources, for the agent to write its answer from | runs alone |
| `knowledge.save` | keeps a note, in the person's notebook when it names no memory; an agent's note waits for a person when the memory says so | asks first, a change; alone for a note in the person's own notebook |
| `knowledge.add_source` | adds a capturing source to a memory | asks first |

A Lua script calls the same tools in code mode, and a workflow's script step gets
`knowledge.search` and `knowledge.save` on `"automation:script_api"`.

As built (#240): `knowledge.search` and `knowledge.ask` are the two generic actions of
`MishkaAutomation.Knowledge.Agent` (`:read_hits`, `:read_answer`; named `read_` so the Library
counts them as reads), which make the reader from the call's person and site with
`caller: :hub` and call the one door; `knowledge.save` is `KnowledgeNote :add` itself (a
master's `:master_add`), so its risk scoring asks first until a site sets it to run alone, or it
keeps a note only its person reads (`alone_when`, `MishkaAutomation.Knowledge.OwnCall`, #381), and a
note through the hub is `added_through: :agent` (`:workflow` from a "Use a CMS tool" step) and waits
while `bot_notes_wait`. With no
`memory_id` an agent's note goes to its person's notebook and the answer names the memory
(`memory_name`, the tool's `loads`) and says in words whether search finds the note yet (`said`,
so a model does not promise it); `MishkaAutomation.Hooks.KnowledgePrechecks` refuses an
input the add would refuse before an Ask first card opens, and the derived
`automation:knowledge_note:add` and `:knowledge_source:add` are skipped, so an agent has one way
to keep a note (the owner's Claude Code test, 2026-12-20). They sit in
their own group `knowledge` and in `all`. A hub reader has no run, so `widest` is not taken
there: it reads every scope its memories and the notes' rules let it. The script step's
`knowledge.search(question, options)` and `knowledge.save(note)` are
`MishkaAutomation.Knowledge.ScriptApi`: the run's step as the reader with `caller: :lua`, a note
kept in the run's project memory by default, as an agent's (the run's `automation_origin`), so it
waits like one. A script's `knowledge.search` counts against neither its memory (#251) nor its
time (#252, `Script.uncounted/2`): a cold question waits on the provider to embed it (1,114 ms
on a Gemini space) with the script's clock stopped, bounded by the embedder's own timeout and by
every host call's waits together (60 s, `config :mishka_automation, MishkaAutomation.Script,
wait_ms:`), and the step's log says how long the search waited. A busy Lua loop still stops at
the script's own limit. `knowledge.add_source` (built, #238) is `KnowledgeSource :add` (`:master_add`
for a master): a crawl, a feed or a folder into a memory the person may write, run as them.

Two step types in a new `knowledge` family, as the Library board lists them: `knowledge.search`
(query, widest scope; `effect: :none`, `repeat: :harmless`) and `knowledge.save` (text or link,
tags, scope; `effect: :undoable`, `repeat: :ours`, keyed by the run, the step and its visit, so a
step tried again inside one run keeps one note, and each run keeps its own).
A workflow and a step name the memories they read and the one they write, shown in the builder's
inspector. A step's reads are rows, so the run page's "What it read" and the note's "Used by
runs" are real, "Not allowed" included. An AI step reads through the same door in the
`"automation:step:before_run"` hook and writes in `after_run`, as the Settings pipeline shows
("In an AI step" below).

As built (#241): `MishkaAutomation.StepType.KnowledgeSearch` and `StepType.KnowledgeSave` sit on
the `knowledge` shelf (`StepFamily.Knowledge`), both added by hooks on `"automation:step_types"`
and `"automation:step_families"` as an extension adds its own. A workflow names what they read and
write in its definition's `knowledge` part (`Workflow.Definition.Knowledge`: `reads`, `writes`),
set in the builder's Workflow tab (`Builder.WorkflowKnowledge`); a step narrows it
(`Knowledge.StepMemories`: a step's memories outside the workflow's are dropped). A run's job
makes its reader once (`Knowledge.RunReaders`, kept by the job's process and the person's
permissions, telemetry `[:mishka_cms, :automation_knowledge, :run_reader]`), and that reader keeps
the site's memories and the run's own project's only, so an admin's run never reads another
project's memory. A search's span says `caller: :step`; a Lua script's `knowledge.search` uses the
same reader. Keep a note answers one effect keyed by the run, the step and its visit (`<run>:<step>:<visit>`),
so a step tried again inside one run keeps one note, and three runs keep three (one each);
the note is an agent's and waits while `bot_notes_wait`. The step hands on that it does: `waits`,
`said` (the same in words) and `note_id`, so a later condition can ask it. The run page reads that
note as it is drawn and says under the step's head that it waits, with its card, or that somebody
shared it (`Run.KeptNote`). A plugin that holds a note as it is kept is seen on the run page alone,
since the step ends before the note is kept. Search runs in a memory run (no run row,
so no reads are kept); Keep a note does not, since a memory run has no outbox. Runs are never
archived: a run-scope note is read by its own run alone. One workflow's "Knowledge it reads", a
run's "What it read" and the Control room's Knowledge box read the real rows.

**What Keep a note takes from the run (#317)**: beside its title and text, a `summary`, a `link` and
`tags`, each typed or a value of the run; a value that is a list gives a tag for each. With a summary
given, no model writes one when the note is indexed. The scope `site` goes to the Site memory, and the
note waits for a person as any note that reaches wider than its project.

**Read a file (`knowledge.read_file`, #317)**: hands on the text of one file of the site's media library
(`{{input.file}}`, its id): a PDF, a text, a web page, or a recording that the site's model for voice
notes writes out (`Capture.read/3` with `write_out:`, so it counts in the run's budgets). It keeps no
note. A file of another site, one that is gone, a kind nobody reads and a recording with no model end
the step with their sentence. In the sandbox it answers a sample. A rule that never allows a tool that
reads the media library (`runtime:media:read`) stops this step too, and one on this step stops the tool
(`Hub.Rules.Names`).

**In an AI step (#314, #338)**: a step reads the approved lessons in its reach before it asks unless its
`notes.lessons` is false (ADR 0067); one whose settings turn `notes` or `keep` on also reads notes, or
keeps its answer after (`Knowledge.StepNotes`; [ai.md](ai.md), "Notes and lessons before"). Two hooks of
the site's step pipeline do it, `Hooks.AddNotesAndLessons` ("Add notes and lessons") and
`Hooks.WriteMemory` ("Write memory"); a site that switches one off gives no step notes, or keeps no
answer, from the next step on. They name no model and no AI module, so they work for any step type
whose settings hold the two fields.

- **Read**: the run's own reader. The lessons (kind `lesson`, `fresh`, of the step, its workflow, its
  project or the site, the nearest first, twenty at most and no more letters than the site's limit,
  `MishkaAutomation.Learning.LessonReach`) in one read, then a search in the memories the step and the workflow name,
  told to leave those lessons out (`without:` of a search), so a lesson takes no note's place. A
  waiting note, a personal one, another workflow's and another site's are in neither.
- **Queries**: the lessons in one read and one insert of those read, none with lessons and both switches
  off. `notes`: the search's own. `keep`: Keep a note's own.
- **Kept**: `run` scope unless `workflow` is set, never wider, never a lesson; one a step and visit;
  it waits where `bot_notes_wait` is on. A note of a run is found by the run's later steps once it is
  indexed, a moment after it is kept.
- **Audit**: `knowledge_notes` warns of a step that reads notes where the person may read no memory.
  `knowledge_waits` is a note, never a hold: what a step keeps in this memory waits for a person first,
  and where to turn that off; the publish window says it too.

Found in the owner's Chrome test (2026-12-20): "Keep it in" and "Knowledge it writes" offer only
the memories the person may keep notes in (`Builder.KnowledgeSetup.writable_choices/1`: the add's
own rule, no linked system's memory, no notebook), and a run fails Keep a note at once with the
reason ("Docs check reads its pages where they are, so it keeps no notes.") instead of answering
an effect that could only fail after the run said Done. The workflow editor's Audit adds
Knowledge's findings on `builder:audit:checks` (`MishkaAutomationWeb.Builder.KnowledgeAudit`):
`knowledge_write` (error) for such a memory, and `knowledge_unread` (warning) when the workflow
names what its searches read and a Keep a note step keeps its notes elsewhere (by default its
project's memory), so a later run never finds them. A Lua `knowledge.save` in a sandbox run keeps
nothing: it answers `{ state = "recorded", title, memory_id, scope }` and logs a line, as Keep a
note writes down what it would keep. The Text tab shows a note's
summary and, under a line, what its text says beside it; a note with no summary shows its text (the
first 2,000 letters of either).

One workflow, several databases (the owner's question, 2026-12-20): a step does not pick a
database, it picks memories, and each memory names the system that keeps its notes (built in:
Postgres with pgvector and full text; or a store a plugin adds on `"automation:memory"`, Qdrant
for one). So step A reads a built-in memory and step B a Qdrant one in the same workflow; a step
naming both reads each store and merges the hits, after the reader's filter, in
`Knowledge.search/3`. The builder shows it: every memory picker (the step's "Memories it reads"
and "Keep it in", the Workflow tab's "Knowledge it reads" and "Knowledge it writes") and the
step's Knowledge lines name the memory with its system, "Support docs · Built in (Postgres with
pgvector)" (`Builder.KnowledgeSetup.labelled/1`, `Knowledge.Systems.named/2`, read in the same one
query); a Knowledge step's Setup puts its memory picker right under those lines, with
"+ Value from a step" after the form; and the inspector's header says "Reads from ..." (or
"Keeps its note in ...") when a step's database is not the built-in one alone
(`StepRail.databases/3`). Proven by `test/mishka_automation_web/builder/step_databases_test.exs`:
two steps on two systems, each run step's reads are its own memory's, "What it read" opens both.

As built (#235): sharing wider is a `KnowledgeShareRequest` (`open → approved | kept_narrow |
taken_back`), with its card a `Wait` of purpose `:share` answered through the card's own
`:answer`, so Decisions lists it beside the Knowledge page's "Asking to be shared wider". A note
asks by itself in its own transaction (`origin`): a site note by someone who may not share stays
theirs alone, a run's its workflow's (`kept`); a move to a wider memory asks instead of moving
(`moved`); a bot's or a workflow's note under `bot_notes_wait` waits held (`held`); a person asks
from the note page (`asked`). A note that is one person's own asks by that person's own hand alone, see
"Who reads a note that asks". `Knowledge.Share.options/4` offers every place up to the one asked,
never wider; approving restamps the note's item and pieces in the answer's transaction, so search
follows with no index job. Keep narrow asks for a reason the asker hears
(`automation:knowledge:share_answered`); Undo (10 minutes, the person who answered, only of the newest answer about the note, and never of a note a person moved since) puts the note
back and opens the request with a new card; `look_again_at` opens an approved one again by an
AshOban trigger. The answer an Undo or that date clears stays in the request's `past`, with who, when and why
(`Changes.KnowledgeShareLog`), so the note's Sharing tab lists every answer, Undo and take-back for whoever reads the note, and each step of the note's own `history` with its person, a move with both memories (an answer that moves the note writes one too). A person who may share answers from Knowledge without the Decisions area
(`Checks.ShareCard`); the card's audience still decides who. Hooks `knowledge:share:asked` and
`knowledge:share:decided`, telemetry `[:mishka_cms, :automation_knowledge, :share, :asked |
:decided]`. A held note's page says who kept it and that no search finds it yet; a run's "What it
read" with more notes opens Knowledge filtered to that run (`?run=`).

**Who reads a note that asks (ADR 0099).** Asking to share a note lets the people who decide read it on
its card, until they have decided. `Decisions.Audience.hub_lock/1` says it for every read of a card:

| Who reads the card | While it waits | Once it was decided |
|---|---|---|
| The person picked to decide, whoever may share notes, a master | the title and the text, and the buttons | the title when the note itself is theirs to read, else that a note asked |
| Anyone else who reads the site's cards | "A note asks to be shared with ...", no text, no button | the same |
| The owner of the note | their note, and "Take it back" | their note and the answer |

A note that is gone cannot be approved, only its card closed. A person's own note opens no request when
an agent or a workflow of theirs wants it to go wider: it stays theirs, and the bell tells them once
(`Knowledge.KeptNotice`, `automation:knowledge:kept`). Their own press opens the card: "Ask to share it wider",
"The whole site" of a capture, or a move by hand (`owner_asked` of the request). An open card of such a note
without that press is in no deck and no number but its owner's, and says at its address that its owner has not
asked, with no button; the owner's own ask takes its place. A person who adds a source to a shared memory asks with it for each page it finds, but
not for one that looks private.

**A held note always has somebody to let it go.** Whichever action leaves a note
`needs_approval`, its open share request is made in the same transaction
(`Changes.KnowledgeNoteHeld`, on every create and update of `KnowledgeNote`): for the place it is
in, for its new place after a move, and again once an old or archived one is back. Approved by
hand, its request ends. One person's own held note opens none: its owner is told, and lets it go with
"Only me" or asks to share it. Nor does a capture that asks "Where does it belong?": its
owner is the one asked, and nobody else is told of it before they answer, as the title may be the
private part. Their answer settles it with the capture, in one transaction (`Capture.place/4`):

| Answer | A text that looks private |
|---|---|
| Only me | found at once, by its owner alone (`:keep_mine`): nobody else ever finds it, so their own choice is enough |
| This workflow, This project | goes there held, with its request; for a person who may share notes (`Share.may_share?/1`) their own answer is enough |
| The whole site | stays in the notebook, held, with a request for the whole site |
| Cancel | archived |

A place said before the text was read (`place:` of `Capture.start/4`) answers nothing about what
is in it: a project's note waits there with its request, and so does each note a source of a project's
memory captures by itself; one in a notebook waits for its owner. After Keep narrow or Take it back a held note has no
request; its page then says that nobody is asked, with "Only me" for its owner and "Ask to share
it wider". "Only me" is said by hand only: no agent of the hub and no run can (`Hub.Rules`, "a
person"). What was never held but looks private (a text kept by a step, Blog's and Document's
records) is held back at the index instead: its row under "What waits" has "Index it anyway"
(`KnowledgeItem :index_anyway`) for whoever manages the memories, and for the owner of a personal
note. A private text a person writes by hand into their own notebook is found by them alone, with
no question.

**A lesson's note and its page (built, #420).** The note of a lesson says above its text that it is one and where it
stands, with "Open the lesson" for whoever may open Checks and learning. There, a lesson has "Open the note" and the
list "Open in Knowledge". An agent reads those of a place with `lessons.active`, one with `lessons.read`, and proposes one with `lessons.propose`
(`MishkaAutomation.Checks.Agent`).

**A lesson in the prompt (built, #339).** "Make it part of the prompt" on an active lesson
(`MishkaAutomation.Learning.Rewrite`) puts it as the last line of the instructions of the step it came from, in
the draft of its workflow: a person may say it in their own words first. The instructions are sent as written,
so nothing in a lesson is read as a placeholder. Checks and learning lists the versions of each prompt
(`MishkaAutomation.Learning.Prompts`): a prompt version is a version of the workflow in which that step asks its
model something else. The lesson stays active until a person retires it.

A model of the job `writing` may work the lesson in instead (`MishkaAutomation.Learning.Wording`): it reads the
instructions, the prompt and the lesson, never an example, and the person sees what it changed before they save it. A
text more than a quarter longer than the instructions with the lesson under them is not offered (`longer`), and one that
repeats eight words in a row of an example says which one, or that it is a held-back one.

**A prompt in shadow (built, #339, ADR 0075).** "Run it in shadow" in a draft's drawer asks the draft's step
the same as each run of the live version did, once that run is over, and the live step's checks read both answers
(`MishkaAutomation.Learning.Shadow`, `MishkaAutomation.PromptShadow`). It runs for as many runs as the person
said, five a minute at most, is paid from what evals may spend in a month, and stops by itself when the draft's
step changes or another version goes live. The run never sees the other answer, and only what the checks said of it
is kept.

**On a share of the runs (built, #342, ADR 0076).** "Try it on 5% of runs" in the same drawer lets the draft answer
for real, as a version that is not live (`MishkaAutomation.Learning.Share`, `MishkaAutomation.VersionShare`). The run's
own id picks which runs take it. The drawer counts what the runs of both versions came to, says nothing of luck before
20 of its runs have ended, and tells why it was taken back. Publishing the draft makes that version live.

**A lesson from a rejection (built, #315).** "Keep this as a lesson" on a decision card, for a
rejection and for a draft sent back, keeps the reviewer's reason as a note of the kind Lesson
(`MishkaAutomation.Knowledge.Lesson`): the reason word for word, "Reviewer said: …" as its title,
"Proposed from a rejected draft, run #48,102" as its source, the run and the card it came from, in
the memory the workflow keeps its notes in, else its project's. It always waits for a person, so no
search and no step finds it, and it asks at once for its project (`origin: :lesson`); whoever
approves it picks the workflow alone or the project. Like any
share request it is a card in Decisions too, so a reviewer who may share notes meets it there next. It stays held when it is edited, or marked old
and fresh again. For the whole site a person asks from the note's page once it is approved. A reason
under ten letters, a sandbox try's card, a cap's card and a card of no run (a share request, an MCP
hub call) keep none, and the switch is not shown where it could do nothing.

Decisions knows nothing of this: an answer, once committed, is told on
`"automation:decision:answered"` (`MishkaAutomation.Decisions.Answered`), Knowledge's own listener
(`MishkaAutomation.Hooks.KnowledgeLessons`) keeps the note, and the card's line then ends with
"Kept as a lesson. It waits in Knowledge." One card keeps one lesson, however often its answer is
handled. An answer that keeps none costs no query more. The words are what a person wrote: data of
the note, never an instruction.

**Lessons on Checks and learning (built, #338).** Nobody has to keep a lesson by hand.

- **The night proposes** (`Learning.Proposals`, 03:00 of the site's own time, looked at hourly by
  `KnowledgeNote :propose_lessons`): what people said was wrong with the answers of one step
  (`Learning.Judged`) in 30 days, two at least, three after a dismissal, becomes one lesson that waits.
  Its words are one sentence of the lesson writer, or the newest reason with no model, no answer, a used month
  or a reason that looks private. A held-back example of a suite teaches nothing.
- **What was repaired is read too** (`Learning.Writer`, [ADR 0107](adr/0107-a-repair-becomes-a-lesson-that-waits.md), #423): a
  check that failed in one round and passed in a later one is read once by the model of the job `lesson_writer`, which answers
  nothing, a new lesson, the same as one there is, or one that takes the place of another. So far this is asked for coding tasks
  ([coding.md](coding.md), "What a repair teaches").
  - **Every lesson waits for a person**, whoever wrote it: the writer, the night, an agent or a run, whatever the memory says.
  - **What it rests on is kept** (`LessonEvidence`): the answers and the repairs, added to and never changed. `outside` marks
    work that had read words from outside the site, and a lesson with one such row stays marked (`Learning.Evidence.outside/2`).
  - **Every question is kept** (`LessonReview`) with what came of it, why, the model and its cost, also when nobody was asked.
  - **Limits:** 300 letters a lesson, twenty questions a day for one workflow (`config :mishka_automation,
    MishkaAutomation.Learning.Writer, a_day: 20`) and the site's month, "Writing lessons may spend at most a month"
    (`automation.learning.month_cap`, $2, 0 switches it off).
  - `Learning.Writer.line/1` answers the model, what it spent this month and the limit, for a page.
- **It is tried first** (`Learning.Trial`, the same hourly action): the suite of its workflow runs once with
  the lesson in every step that reads lessons (`"lesson"`, `AI.Evals.Tried`), beside the answers of now,
  and the row says what it found. **This asks the model with no person asking.** A trial costs a run of the
  suite, and a second one when the answers of now are missing, each within the suite's cap. So it happens
  once a lesson, for a lesson proposed in the last day, on a suite that has examples and a reader and does
  not run by hand only, and never takes the turn of a run a person asked for. `runs_on: :hand` turns it off
  for a workflow. A lesson kept from a card by hand has no trial.
- **A person decides** (`Learning.Lessons`, the section `Checks.Lessons`): Approve with the place it
  reaches (the step, the workflow, the repository it came from, the project, the site), Dismiss, Retire with a reason, Bring back, each
  with Undo. They are the lesson's share request and the note's own steps, so Knowledge and Decisions
  tell the same.
- **Who reads what** (`Learning.LessonReach`, #422): one read answers the lessons of a place for an AI step, a coding task
  ([coding.md](coding.md), "Its lessons") and the fingerprint of a result: the narrowest reach first (step, workflow,
  repository, project, site), then the one approved last; after the plugins of `"automation:lessons:pick"`; twenty at most and
  no more letters than "Letters of lessons a step reads" (`automation.learning.letters`, 500 to 20,000, 3,000 as shipped).
  A lesson is read whole or left out, and the step's log names the ones left out.
- **Which places it may be given** (`Learning.LessonPlaces`): each with its name, its page and what it holds, such as
  "3 AI steps and 1 coding agent", and none to a person who may not pick it. A repository is a place of a lesson that
  came from work on one: only coding tasks of its project on it are given it (ADR 0106).
- **What it changed** (`Learning.Effect`): the answers on its step's card approved the first time, 30
  days before it was active and since, as two counts. Under ten on a side it is too early to say; with
  fewer since, a person is asked whether to retire it. Never a percent, never a proof.

## The SDK and its test kit

As built (#244). What another developer writes, and the line that proves it; the guide with a
complete hook for each is `docs/knowledge-plugins.md`, and the published modules are the ExDoc
group "Knowledge SDK" of `mix.exs`:

| To add | They write | Prove it with |
|---|---|---|
| a linked source | a `Knowledge.Source` module or a plain map | `MishkaAutomation.Test.KnowledgeSourceCase` |
| a capturing source | a `Knowledge.Source` with `fetch/2` (and `inputs:` for its own keys) | the same case |
| a file format | a `Knowledge.Parser` | `Test.KnowledgeParserCase` |
| a way to cut | a `Knowledge.Chunker` | `Test.KnowledgeChunkerCase` |
| facts on an item | a `Knowledge.Enricher` | `Test.Knowledge` (`note!/2`, `index!/1`, `item/1`) |
| an embedding service | a `Knowledge.Embedder` | `Test.KnowledgeEmbedderCase`, then `Test.Knowledge.space!/3` |
| a store | a `Knowledge.System` | `Test.KnowledgeSystemCase` |
| a search arm, a reranker | a `Knowledge.Retriever`, a `Knowledge.Reranker` | `Test.KnowledgeRetrieverCase`, `Test.KnowledgeRerankerCase`, then `Test.Knowledge.reranker!/3` |
| eval cases | a hook on `"knowledge:eval:cases"` | `Test.KnowledgeEval` (`suite!/3`, `run!/2`, `assert_case/3`) |

`MishkaAutomation.Test.Knowledge` gives a test the rows and the jobs: `memory!/2`,
`linked_memory!/3`, `note!/2`, `reader/2`, `index!/1`, `sweep!/1`, `space!/3` and `embed!/2`,
`reranker!/3`, `voice_model!/3`, `media_file!/3`, `capture!/4`, `search/3`, `assert_found/3`, `refute_found/3` and `refute_leaks/2`
(every hit is a record the reader reads through its own resource). The stubs
`Test.KnowledgeStubEmbedder` (vectors from word lists the test names, `script/1` for a snooze or a
failure) and `Test.KnowledgeStubReranker` keep tests off every provider; `watch_telemetry/1` is
`Test.Case`'s.

The kit is proved usable alone by `OutsideNotes` (`test/support/outside_notes/`, its tests in
`test/outside_notes/`): an extension that adds a linked source, a capture, a parser, a cut rule,
an enricher, an embedder, a search arm, a reranker and eval cases through hooks only, and passes
each case and a whole-path test with the kit alone. `sdk_boundary_test.exs` fails when it names a
module outside the published groups, when a snippet of the guide no longer matches its code, and
when a Knowledge event of `MishkaAutomation.Events` is plugged into by no test. The store's kind
is proved by the reference store in `test/support/knowledge_reference_system.ex`.

## Scale

- **Filter first, at every size.** A query names its site, so it reads one partition. Inside it
  the meaning arm picks (`Retriever.Meaning.path/3`, as built in #245): up to 20,000 embedded
  vectors, or a run's search narrower than its project, the reader's filter on each vector's
  piece and an exact sort (perfect recall, 3 to 5 ms over 2,000 vectors); past that, the HNSW
  index of the space's size alone (site, space, size), its candidates then read through the
  reader's filter, and the exact sort when they are too few. Search sets
  `hnsw.ef_search` (the site's "Candidates the meaning index looks at", 100 by default) and
  `hnsw.iterative_scan = relaxed_order` itself, in its own transaction, so it does not hang on
  the server's defaults (pgvector 0.8 ships iterative scans off and `ef_search` at 40; the owner's
  Mac runs 0.8.7, CI 1.0.0).
- **An index is shared by its partition's sites.** A scan of it for one site walks past the
  others' vectors, and ends after 20,000 of them (`hnsw.max_scan_tuples`), so a site whose
  neighbours are closer to the question got nothing from it. Two things hold that off (2026-12-23):
  the exact sort orders by the plain distance, `embedding <=> question`, which no index is built on
  (they are built on the `halfvec` of a size), so no statistics can make the planner read the index
  there; and an index scan that comes back short, or whose pieces the reader may mostly not read, is
  followed by the exact sort. Measured on 2,000 vectors beside 30,000 closer ones of another site,
  with the statistics of before that site came: 0 of 50 pieces found before, on either
  path; 50 of 50 now, in 30 ms (exact) and 100 ms (index, then exact) under load (`scale_test.exs`;
  `plans_test.exs` holds the same on 3,000). On a site of 60,000 vectors a reader of all of it is
  answered as before (12 to 17 ms), one of an 8% project gets 50 pieces in 41 to 47 ms where three
  rounds of the index gave 17 to 35 in the same time, and one of 32 to 40% waits 76 to 95 ms where
  three rounds took 24 to 44. At most four queries, where three rounds took up to eight.
- **Planned for its values.** The arms of one search run in one transaction with
  `plan_cache_mode = force_custom_plan` (`Retriever.planned/2`). A prepared statement is
  otherwise planned once for any value after five runs; that generic plan knows neither the site
  (no partition pruning at plan time) nor the question's vector (no HNSW scan), and the large site
  took 1.2 to 1.5 s a search that way, against 0.15 to 0.35 s planned for its values.
- **Why partitions.** pgvector's guide says a shared approximate index lets one tenant's vectors
  lower another's recall and speed, and names list or hash partitioning as the answer. Hash
  partitions by `site_id` give that with a fixed number of tables, a GIN and an HNSW per
  partition, and maintenance one partition at a time. Stage 0 proves `mix ash.codegen` writes
  them; if it cannot, the tables stay whole with a b-tree on (`site_id`, `space_id`), and the ADR
  is amended.
- **Size.** A piece is about 1.2 KB of text and as much again for its `tsvector`. A 1,024 vector
  is 4 KB in the table and about 2 KB in a `halfvec` index. A million pieces is about 3 GB of
  pieces, 4 GB of vectors and 2 to 3 GB of index: one ordinary Postgres server.
- **Writes.** HNSW inserts cost more than b-tree ones, so the embed queue's limit is the write
  limit. A first import of a large site is many small jobs, not one.
- **Cost.** Embedding cost is tokens times the model's price in `llm_db`; a re-embed shows it
  first. The hash check means an edit costs its changed pieces only, and the question cache means
  a repeated question costs nothing.
- **Kept small.** Old versions keep their text, not their pieces. The search log keeps its rows
  365 days (the site's "Keep the Knowledge search log for", 30 to 730 days; `KnowledgeSearch.purge`,
  nightly, 1,000 rows a slice; a run's reads keep their row with no search) and the day counters
  for good. A retired space's vectors are deleted by the embed job, and an archived note past
  its 90 days by the sweep (`purge_test.exs` holds all three, and that nothing else goes).
- **The sweep reads what changed.** A linked memory's 15-minute sweep reads the records whose
  `updated` moved since its cursor, so its cost follows the writes, not the size of the source;
  the read of every id runs once every `full_sweep_hours` (a day by default). The source's
  resource should index `updated` beside its site for that read to stay an index scan. Measured
  on 10,000 entries (`sweep_test.exs`): 10,000 records read by the first sweep, 1 by the next
  after one edit, 9,999 by the daily one after one delete.
- **Fair queue.** An embed job is one batch of one site, and it queues the site's next batch at
  its end, behind any other site's waiting job; so a site importing 100,000 pieces delays a small
  site's first batch by one job at most (`embed_fairness_test.exs`).
- **Proof.** A `:scale` test (`scale_test.exs`, tagged, about 20 minutes and 5 GB while it runs)
  fills 500 sites with a million pieces in set-based SQL (`MishkaAutomation.Test.KnowledgeScale`)
  and asserts the plans (one partition, the GIN index and HNSW on the large site, an exact sort
  on a small one, no whole-partition scan), the query counts and the 95th percentiles. The
  default run holds the same shapes on a few hundred rows (`plans_test.exs`) and on 10,000
  (`search_bench_test.exs`, `:bench`).

### Measured (2026-12-20, #245 and #248)

The owner's Mac (Apple silicon, 16 GB, Postgres 18.7 with its default 128 MB `shared_buffers`,
pgvector 0.8.7), with other work running (load 3 to 15); 999,665 pieces of 60 words drawn by
Zipf's law from 3,000 words, each embedded at 384 by the stub embedder; 500 sites in 8 hash
partitions; the large site holds 200,000 pieces in six memories (60% the site's, 8% each of five
projects), the middle one 2,000, the small one 100. Questions are three to five common words; 40
searches each, the search's own span, without the embedding call (the stub embedder).

| What | Before #248, p50 / p95 | After #248's first pass | Now (second pass), p50 / p95 | Mark (p50) |
|---|---|---|---|---|
| Large site, words, Automation admin | 290 to 526 / 500 to 1,011 ms | 117 to 174 / 187 to 380 ms | 73 / 105 ms | 150 ms: met |
| Large site, hybrid, Automation admin | 290 to 619 / 440 to 1,108 ms | 113 to 204 / 172 to 301 ms | 132 to 139 / 198 ms | 150 ms: met |
| Large site, words, project member (permission filter) | 140 to 293 / 240 to 508 ms | 69 / 103 to 105 ms | 47 to 63 / 66 to 100 ms | 150 ms: met |
| Large site, hybrid, project member | 145 to 391 / 250 to 613 ms | 79 to 82 / 116 to 117 ms | 53 to 61 / 75 to 81 ms | 150 ms: met |
| Middle site (2,000), words / hybrid | 16 / 25 ms | 8 to 9 / 19 ms | 14 to 15 / 20 to 21 ms | 100 ms |
| Small site (100), words / hybrid | 3 / 6 ms | 6 / 15 to 17 ms | 6 to 8 / 9 to 18 ms | 100 ms |

The last two columns are one A/B run (2026-12-20, load 4 to 7, the owner's settings untouched),
the first pass and the second taking turns twice on the same data; the range is the two turns.
A hybrid search's spread is the meaning arm read cold (below): the first pass answered 113 ms on
the turn its HNSW pages were warm.

Before #245 the large site took 1.3 s by words and 2.7 s in hybrid mode: the meaning arm read
840,000 blocks of pieces and sorted them (it never reached HNSW), and the "Looked in" window
spilled to disk. #245 brought the HNSW read to 2 to 11 ms (3,100 blocks). #248 the words arm:
about 13,000 of the 200,000 pieces match a question of common words, and its two queries of 130
to 180 ms (the ranking) and 50 to 100 ms (the counts per scope) are now one of 40 to 90 ms
(`Retriever.Words`): each text search config is a literal, so the question's `to_tsquery` is a
constant of the plan instead of parsed for every match (a third of the time); the counts are a
window of the ranking query; the reach filter is one the planner estimates; and the `simple`
pieces have a GIN index of their own (6 of 52 ms). The 10,000-piece bar (`search_bench_test.exs`)
answers in 8 ms by words and 14 ms in hybrid mode (median).

What is left on the laptop is the meaning arm read cold: the large partition's HNSW index is
352 MB and its vectors 2 GB against 128 MB of `shared_buffers` and little free memory, so a
question whose part of the graph left memory reads 100 to 300 ms from disk, where a warm one
takes 2 to 8 ms (the same question asked again). Of the admin's hybrid search at 132 to 139 ms,
the meaning arm is up to 68 ms at p50 when it reads cold and 3 ms warm.

A run on a cluster of its own with 1.5 GB of `shared_buffers` and 4 GB `effective_cache_size`
(2026-12-20, `POSTGRES_PORT`, the owner's Postgres untouched; other tests ran beside it) showed
that memory is not all of it: the HNSW read stayed at 3.5 ms (3,221 blocks) on every question,
but the words arm's ranking still read 51,945 blocks in 98 to 111 ms, all from memory, and the
admin's hybrid search answered at p50 222 ms and p95 414 ms (words 98 / 219 ms; a project member
70 / 150 ms by words and 89 / 136 ms hybrid).

**#248's second pass** (`Retriever.Words`, ADR 0040) took the ranking query from 52,000 blocks
in 64 to 90 ms to 12,000 blocks in 26 to 37 ms:

  * `ts_rank_cd` over 13,000 matches was 29 ms of it; `ts_rank` takes 5. The arm now orders
    every match by `ts_rank × coverage²`, keeps four times its limit, and ranks those by
    `ts_rank_cd × coverage²` in its second query, which reads them anyway. On the scale data
    (40 questions, and 40 more of one to four common words) and on 60,000 pieces of 300 words
    whose words repeat (40 questions), the best 50 were the same 50 in the same order 79 times of
    80; the 80th kept 42 of 50 and its best 10. A site whose question matches fewer than 200
    pieces is ranked exactly as before, which is every question of the live eval suite;
  * the reader's filter joins each match to its memory and its item. Postgres prices a
    memory's matches by the average memory's (143 rows against 2,220), so it read the GIN index
    once for each of the admin's six memories and looked each of 13,320 matches' items up alone
    (40,000 blocks). The ranking query runs with `enable_nestloop` off, for that query only: one
    GIN read, the memories and the items hashed;
  * a piece's `tsvector` has storage `MAIN`. A piece of 300 words (the chunker's target) is a row
    past 2 KB, and Postgres moved its largest column, the `tsvector`, to TOAST, which the
    recheck, the rank and each coverage lookup then read again: on 60,000 such pieces, ranking a
    common word's 13,000 matches took 74 ms out of the row and 19 ms in it. The scale data's
    pieces (60 words) are not moved, so the table above does not show it.

**On a quiet machine, and at the size of a big normal site** (2026-12-25, `scale_test.exs` alone on
GitHub's `ubuntu-latest`: 4 cores, 16 GB, Postgres 18 with its default settings in a container,
pgvector 1.0.0; the same million pieces over 500 sites, 40 searches each). The first column is the
large site with 100,000 of them, the second with 200,000:

| What | Site of 100,000, p50 / p95 | Site of 200,000, p50 / p95 |
|---|---|---|
| Words, Automation admin | 73 / 99 ms | 173 / 235 ms |
| Hybrid, Automation admin | 86 / 112 ms | 187 / 259 ms |
| Words, project member (permission filter) | 55 / 70 ms | 120 / 172 ms |
| Hybrid, project member | 73 / 96 ms | 135 / 186 ms |

So a site of 100,000 pieces is answered under 150 ms at the 95th percentile, and one of 200,000 is
not: about 260 ms there. Its time is the words arm, which ranks every match of the question's common
words; the meaning arm took 3 ms on both. A site of 2,000 pieces took 25 to 30 ms by words and 39 to
44 ms in hybrid mode, one of 100 took 19 to 23 and 25 to 30 ms (p50): these cores are slower than the
laptop's.

**Deploy note.** On a server, give Postgres memory for the large partition's HNSW index and its
GIN indexes (about 1.3 GB at a million pieces): `shared_buffers` at a quarter of the server's
memory and `effective_cache_size` at about three quarters, so a cold part of the graph is never
read from disk. It keeps the meaning arm at a few milliseconds; it does not shorten the words arm.

The `:scale` test holds the large site's 95th
percentile at 400 ms by words and 600 ms in hybrid mode, about half as much again as the loaded
laptop measured, so the shape before #248 (1,000 to 1,100 ms) fails it.

| Build | Time |
|---|---|
| Writing a million pieces and vectors (set-based SQL) | 669 s |
| GIN indexes on the pieces' `tsvector` (`simple` and the rest) | 7 to 63 s (158 MB) |
| HNSW index at 384 (`halfvec`, `maintenance_work_mem` 1 GB) | 436 s (1.1 GB) |
| Embed job, stub embedder (16 texts a call) | 100 to 120 pieces a second |
| On disk | 1.5 GB pieces, 2 GB vectors, 5.1 GB in all |

The embed job's time is nearly all the vector insert into a partition with an HNSW index of
200,000 rows (40 inserts, 4.9 s of 6.2 s for 640 pieces), as "Writes" says: a real embedder's call
is slower than that.

## What changed against the older plan

- **Knowledge comes before the AI steps** (owner, 2026-12-19). #23, #39 and #68 said "Blocked by
  #18". Everything that needs a model (summaries and tags by a model, a written answer, lessons a model writes,
  the AI step's hooks) is one later sub-issue; the rest needs no model.
- **A read-only memory of another extension is a linked source**, not a second search engine. The
  board's drawer stays true for the admin (nothing is listed as a note, a draft is never found);
  what changed is that the extension writes a dozen lines and no search of its own.
- **`"automation:memory"` is the store's event**, with the four calls the board names.

## Sources

- pgvector 1.0.0 README and CHANGELOG (<https://github.com/pgvector/pgvector>): filtering,
  multitenancy, half-precision indexing, vectors of several sizes in one column, hybrid search,
  iterative scans (off by default in 0.8, which the owner's Mac runs: search sets them itself).
- Ash AI 1.5.6 (`deps/ash_ai`: `README.md` "Vectorization", `lib/ash_ai/embedding_model.ex`,
  `lib/ash_ai/embedding_models/req_llm.ex`).
- ReqLLM 1.33 (`deps/req_llm`: `ReqLLM.embed/3`, `ReqLLM.Rerank`, the provider table).
- AshPostgres 2.16 (`deps/ash_postgres`: `documentation/topics/advanced/partitioned-tables.md`,
  `lib/functions/vector_cosine_distance.ex`, `lib/types/tsvector.ex`).
- Chroma, "Evaluating Chunking Strategies for Retrieval", 2024
  (<https://www.trychroma.com/research/evaluating-chunking>).
- Anthropic, "Introducing Contextual Retrieval", 2024
  (<https://www.anthropic.com/news/contextual-retrieval>).
- Cormack, Clarke and Büttcher, "Reciprocal Rank Fusion outperforms Condorcet and individual rank
  learning methods", SIGIR 2009.
- `agentjido/jido_memory` 1.0.2 and `agentjido/jido_eval` READMEs and `mix.exs`, read 2026-12-19.
