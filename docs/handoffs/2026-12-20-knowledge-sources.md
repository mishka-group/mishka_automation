# Handoff: Knowledge stage #238, sources that capture by themselves (2026-12-20)

The plan is #228 (`docs/knowledge.md`, "Sources", "Back-pressure", "MCP, Lua and workflows"; ADR
0037). This stage is on `master`.

## What is built

- **`KnowledgeSource`**: one row a source (kind, address or folder, `every`, `depth`, `cap`,
  memory, `hold_private`, `on`, `archived_at`), its person (`by`) and its next time. `:add` /
  `:master_add` / `:edit` check it with `KnowledgeSourceAdd` (the kind runs by itself, its
  `check_source/1`, a memory the person may write, a folder of the site). `:turn`, `:run_now`
  (refused while off), `:remove` (sets `archived_at`) and `:bring_back`; `:purge` a day later.
- **The run**: AshOban `:run` on `knowledge_capture`, scheduler every 5 minutes on `automation`.
  `Knowledge.Sources.run/2` (option `now:`): actor lookup, back-pressure (20 running captures
  snooze it 10 minutes), the day's cap in the site's time zone, `entries/2`, then each new entry
  a `KnowledgeCapture :from_source` placed at once in the memory, a changed one a new version
  (`KnowledgeNote :edit`), a missing one gone. `KnowledgeSourceEntry` remembers each key and hash.
- **Sources**: `Source.Crawl` (robots.txt by `Source.Robots`, RFC 9309; pace per host; noindex;
  500 pages, 50 MB), `Source.Feed` (RSS and Atom by `:xmerl_sax_parser`, entities refused),
  `Source.Folder` (a core `MediaCategory`, the formats `file` reads).
- **Page**: Capture's "Sources that capture by themselves" list (`Templates.KnowledgeSourceRows`,
  realtime), "Add a source" (button and header action, `KnowledgeSourceAdmin` form), the drawer
  (`Knowledge.SourceActions`: What it keeps, Where it goes, Last run, Last week; Remove with Undo,
  Edit, Run it now, Close).
- **Hub**: `knowledge.add_source` (asks first). **Test kit**: `Test.Knowledge.serve_site/1`,
  `source!/3`, `run_source!/2`, `run_sources!/0`.

## Tests

`knowledge/sources_test.exs`, `knowledge/source/{robots,crawl,feed}_test.exs`,
`knowledge_sources_page_test.exs`, `hub/knowledge_tools_test.exs`, `oban_queues_test.exs`.

## Open

- A chat room kind waits for a channel plugin (#46, TODO.md).
- The Chrome pass by Haiku in both roles (#238 "Done when").
- Gotchas: FRICTION.md 2026-12-20 rows on the folder picker, xmerl, robots redirects, `archived_at`
  and bidi isolates in test text.
