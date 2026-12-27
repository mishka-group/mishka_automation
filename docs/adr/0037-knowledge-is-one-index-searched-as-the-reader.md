# 37. Knowledge is one index every source ends in, searched as the reader

2026-12-19. #228 (the plan), #23, #39, #68. Status: accepted; point 6 proven from running code by
stage 0 (#229, 2026-12-20), with what it costs below.

## Why

The owner asked for a memory that is a plugin at every point, an SDK for other developers, works
with no AI key, never answers a record its reader may not read, and holds at millions of pieces.
The older plan (#23) put embeddings on the note with Ash AI's `vectorize` and let another
extension answer searches itself behind `automation:memory`. Read against the code and the newest
sources (`docs/knowledge.md`), both would have broken a rule: a model fixed when the code
compiles, and a second search engine per extension that the first results could not be ranked
with, each one writing its own permission check.

## The decision

1. **Every source ends in one shape.** A source hands text; Knowledge keeps an item (hash, reach,
   state) and its pieces. A capturing source makes notes, which are then the truth. A linked
   source names an extension's resource and its read action; its records stay the truth, nothing
   is listed as a note, and the index follows them. The extension writes no search, no chunking
   and no call to a model.
2. **Eight plugin kinds, found like step types** (`MishkaAutomation.Plugins`, a
   `GuardedStruct.Contract` each): source, parser, chunker, enricher, embedder, memory system,
   retriever, reranker. The memory system (the store) is on `"automation:memory"`, the name the
   board shows; the others on `"knowledge:<kind>"`. Moments a plugin may change or refuse are
   plain hooks (`"knowledge:search:before"` and the rest). Every step emits
   `[:mishka_cms, :automation_knowledge, …]`.
3. **Ash AI's `vectorize` is not used.** It fixes one embedding model and its size per resource at
   compile time and embeds whole attributes. A site picks its model in Settings, a model changes
   with no deploy, and text is cut into pieces first. `ReqLLM.embed/3` and `ReqLLM.rerank/2` do
   the calls behind the embedder and reranker contracts; `llm_db` gives sizes and prices.
4. **Full text is the base, meaning is added.** With no embedder a search is Postgres full text
   and says `mode: :words`. With one, a second arm runs and the two are joined by reciprocal rank
   fusion (`k = 60`), which needs no tuning and gives the two shares the board draws. A piece not
   yet embedded is still found by its words.
5. **The filter runs before ranking, and the source's own policy has the last word.** For notes
   the filter is the piece's Ash policy, run as SQL: site, memory, scope. For linked records,
   reach tags on the pieces filter before ranking, and then the source's own read action, as the
   reader, checks the best candidates. A tag that is out of date costs a refill, never a leak.
   One door, `MishkaAutomation.Knowledge.search/3`, serves the page, the step, the hub tool and
   Lua.
6. **The built-in store is Postgres with pgvector 1.0.** Vectors of several sizes in one `vector`
   column, a partial `halfvec` HNSW index per size (384, 512, 768, 1024, 1536, 3072), pieces and
   vectors in hash partitions by `site_id`, all written by `mix ash.codegen`. **If stage 0 shows
   the generator cannot write partitions**, the tables stay whole with a b-tree on (`site_id`,
   `space_id`), iterative scans do the filtered search, and this point is amended.
   **Proven 2026-12-20 (#229):** the generator writes all of it (`docs/agents/ash.md`,
   "Knowledge's tables"). Two costs came with it: the primary key is (`id`, `site_id`), and
   AshPostgres can neither upsert on a partitioned table nor name the key a row took, so only
   the system writes pieces and vectors, by their hashes, with no upsert. The weighted
   `tsvector` is kept by a trigger, since AshPostgres writes no generated column. pgvector is
   installed through the host's repo from the extension's application env
   (`BootHandler.postgres_extensions/2`), and a server without it stops with one sentence.
   **Measured 2026-12-20 (#245), on a million pieces:** the planner does not reach HNSW by itself
   through the reader's filter, and a prepared statement's generic plan reaches neither the
   partition nor the index. So the meaning arm picks its path: an exact sort through the filter
   up to 20,000 vectors, past that the HNSW index of (site, space, size) alone with its
   candidates read through the filter, and since 2026-12-23 the exact sort when they are too few
   (a partition's index holds other sites' vectors, and a scan of it can end among them); the
   exact sort orders by the plain distance, which no index can answer; and the arms of a search
   run in one transaction that plans each query for its values and sets `hnsw.ef_search` (a site
   limit) and iterative scans itself, so a server on pgvector 0.8 (iterative scans off) answers
   as 1.0 does. The numbers are in `docs/knowledge.md`, "Scale".
7. **A change of embedder model builds a new space beside the live one**, and swaps in one update
   once it is whole, its eval passed and no plugin held it. An edit embeds only the pieces whose
   hash changed.
   **Built 2026-12-20 (#236):** a space is one site's, not one memory's; a site's first space is
   live at once and fills while search uses what is embedded. The swap waits for no plugin hold
   (`"knowledge:space:before_swap"`); the eval gate is in since #242: the swap asks the
   site's suite to run on the new space and waits, and a run under the bar holds the space. The meaning arm keeps point 5
   with one change of means: it ranks the vectors as the system under the reader's own filter
   (memories, tags, ladder, moved onto the piece), so the vectors' policy does not join the pieces
   a second time, then reads the ranked pieces as the reader; the hybrid leak property holds it.
8. **Accuracy is a suite**: questions with the notes that must come back, graded by "in the first
   three results", with recall and the mean reciprocal rank kept per run. It runs on demand, after
   a memory grew, before a space goes live and each night. Its rows have the shape of #43 and #69.
9. **Knowledge is built before the AI steps** (owner, 2026-12-19). What needs a model is one last
   stage (#247).

10. **A source that captures by itself is many captures, not a second pipeline** (#238). A crawl,
    a feed or a folder answers entries with a key and a hash (`entries/2`); each new one is a
    `KnowledgeCapture` that walks the same five steps as a person's, placed at once in the
    source's memory, and a changed one is a new version of its note. What the source remembers
    of its keys (`KnowledgeSourceEntry`) is the only new store; the cap, robots.txt and the pace
    are the source's, the parse, cut, embed and permissions stay the index's.

11. **A run never reads a personal note, not even of the person who started it** (#246,
    2026-12-20). A workflow run is shared work: its project's viewers read its output, so a
    personal note it found would reach them. A personal note is found only by its owner's own
    direct searches: the Knowledge page, their own agent key over the hub, their own Lua outside
    a run (a Test run in the Builder). The reader of a run (`Knowledge.RunReaders`,
    `Reader.for_run/4`) and of an eval suite, whose results every reader of the suite sees, is
    made with `personal: false`: search filters the personal scope out before ranking
    (`Search.base/2`, and `Filter.personal` for a plugin store), and a run holds no notebook, so
    Search Knowledge, Keep a note's choice of memory, Lua's `knowledge.search` inside a run and an
    eval suite never reach one; the Builder's memory pickers offer none. Not chosen: leaving
    personal hits out of the step's output only, which would still rank them and count them in
    "Looked in".

## What it costs

- A linked source's text is held twice: in its record and in the index's pieces. That is the price
  of one ranking over every source and of search that works when the other extension has none.
- A search of linked records makes one more read per source resource among its candidates.
- Vectors are apart from pieces, so a hybrid search joins two tables, and a site pays for two
  spaces while a model changes.
- Eight kinds are more names to learn than one. Each has a default, so a site and a developer who
  add nothing still have a working Knowledge.

## Not chosen

- **`vectorize` on the note**: point 3.
- **Each extension answers search itself**: no shared ranking, a permission check per extension,
  and a developer who must run a model.
- **A filter after ranking only**: the first results of a strict reader come back empty, and a
  count of what was dropped tells the reader what exists.
- **A vector database as the default**: a second service for every site, when Postgres holds the
  rows, the policies and a million vectors on one server. It is a memory system plugin.
- **IVFFlat**: it is built from rows that must exist first and its lists are retuned as it grows.
- **`jido_memory`**: Jido 2.4, records by namespace with no site or policy, no vector search
  (`docs/agents/jido.md`).

## Amended (a held note, 2026-12-23)

A personal note that is held, because its text looks private, is let go by its owner's own choice,
"Only me": by point 11 nobody else finds it and no run reads it, so there is nothing for another
person to decide. Anything wider waits for a person who may share notes, and a held note's request
is made in the transaction that holds it. A personal one opens none until its owner asks by hand
(ADR 0099).

## Amended (whichever way a run reads, 2026-12-23)

Point 11 holds for every read that comes from a run, not for the search alone. The rule is the read
policy of each record with something of one person's (`Resources.Checks.KnowledgeReach`; outside
Knowledge `Resources.Checks.OwnRow`), so a list, one row by its id, a count, an aggregate, a filter
through a relation, a loaded relation, a call's `include` and a script's `cms.call` all meet it.

A read says it comes from a run in either of two ways (`Engine.Origin.in_run?/2`): the person a step
is handed is marked as one a run acts for (`Origin.acting/2`), so a step type that passes nothing but
its actor is covered; and the shared context of a call that comes over the hub or the API holds the
run's origin.

- **What a run does not read**, whoever it acts for: a personal memory; a personal note with its
  versions, items, pieces, vectors and days; what an older run read of one; a request to share one and
  its card; a source that fills a personal memory; its person's own searches and captures; the agent
  keys, hub calls and sign-ins a person sees only because they are theirs; the files they asked for and
  their bulk actions. The tools of the bell's notifications are Never for a run.
- **What a run writes.** It keeps no personal note. A step's `knowledge.save` that names no memory keeps
  the note in its project's memory, for its workflow; one that asks for the scope `personal` is told
  to name another.
- **A source that fills a personal memory is its owner's alone outside a run too**, as its notes are: its
  name and address say what the person follows, so no list, count or page shows it to anyone else, a
  master among them.
- **What does not change.** The person outside a run, on the pages and over their own agent key, reads
  what is theirs. What a permission opens, such as the site's agent keys to who manages the hub,
  stays open in a run.

Not chosen: a rule in each tool, which the next tool would not have.

## Amended (#243, 2026-12-20)

A memory system a plugin adds is behind the same door and is not trusted: Knowledge hands it the
reader's filter as data, checks every piece it answers against that filter, then reads the
candidates' items as the reader before anything is fused. A store's `read/2` and `forget/2` take
item ids (one note), not piece ids. Rerankers order only the best 30 verified hits and never see a
piece the reader may not read.


## Amended (#245, the sweep, 2026-12-20)

A linked memory's 15-minute sweep reads only the records whose `updated` moved since its cursor
(five minutes of overlap), and the read of every id runs every `full_sweep_hours` of the source
(24 by default) to find what is gone with no event; a source with no `updated` is read in full each
time. Freshness of a lock that changes with no write of its own rests on the read as the reader,
which this ADR already makes the last word. Not chosen: a deletion log per source (each extension
would keep one), and a full read every 15 minutes (its cost grows with the source, not the writes).
