# Knowledge: security review

The review #246 asks for, of Knowledge once its stages are in (#229 to #245), the way
`docs/hub-security-review.md` is the hub's. Read in the code on `master` (`e4b733d3`) on
2026-12-20. Earlier the same day `cross_site_test.exs` gained Knowledge's cross-site writes and
two rules that let every person run a system's write were closed (`5d55b1e1` the eval rows,
`5c0cb76e` `KnowledgeMemory :provision`, `a7321f64` the sources'); this review goes past them.

`test/mishka_automation/knowledge/security_review_test.exs` holds the fences this review closed
and the one about secrets in logs and events.

## What was checked, and the test that holds it

| Question | Answer | Held by |
|---|---|---|
| Another site | Every row carries `site_id` (attribute multitenancy); search reads as the reader on one site (`Reader.new/2`); a person's write under another site's tenant is refused. | `cross_site_test.exs`, `search_leaks_test.exs` (a second site), `hub/knowledge_tools_test.exs` |
| Another project | A project's memory and a note of a project, a workflow or a run are read by its people (`KnowledgeReach`, as SQL, before ranking); a run reads its own project's, never another's. **Fixed:** a writer of the Site memory could keep a note for any project (below, 1). | `search_leaks_test.exs`, `notes_test.exs`, `workflow_steps_test.exs`, `security_review_test.exs` |
| A personal memory or note | Read by its owner alone, a master and a holder of all of Automation included; a run's reads of one are hidden from others (`KnowledgeRead`, `of: :log`). **Fixed:** an eval result kept the title of its reader's personal note (3); a run's step output held its person's personal notes (4): a run and an eval suite now read none. | `search_leaks_test.exs`, `search_test.exs`, `workflow_steps_test.exs`, `script_api_test.exs`, `security_review_test.exs`, `Test.KnowledgeSystemCase` |
| A linked record with a stale tag | Its reach tags filter before ranking, then the hit is read again through its source's own read action as the reader; a refused one is dropped and told on `[..., :hit, :refused]`. **Fixed:** a record its source gave no tag reached every reader before ranking (2). | `linked_test.exs`, `lock_reach_test.exs`, `test/outside_notes/contracts_test.exs`, `security_review_test.exs` |
| A master on one site | A master names the site (the address or the hub's `site` option); with none, search answers "Name the site to search." | `hub/knowledge_tools_test.exs` |
| An agent's key, a read-only key | `knowledge.search` and `knowledge.ask` run as the key's person through the one door; `knowledge.save` and `knowledge.add_source` are changes a read-only key never has; a save into the person's own notebook runs alone by the tool's default (`OwnCall.alone?/3`), and what it kept is found by no search before that person let it be; `add_source` asks a person first; every call counts against the caller's calls a minute (`Hub.Call`). | `hub/knowledge_tools_test.exs`, `hub/security_review_test.exs` |
| A held note | A note an agent keeps waits while the memory says so (`bot_notes_wait`); a held or waiting note has no item, so search never finds it, and every hub tool that answers a note tells its title and state without its text (`Knowledge.AgentWords`); every write path (page, capture, source, linked record, hub, Lua, Keep a note) ends in `Knowledge.Index`, which holds back a key, an email or a phone number until a person approves it, and an edit takes that approval away again. A held note has its request in the same transaction; "Only me" lets it be found by its owner alone, by their own hand, never through an agent or a run (`Changes.KnowledgeNoteHeld`, `:keep_mine`). | `held_note_test.exs`, `index_test.exs`, `capture_test.exs`, `before_save_test.exs`, `hub/knowledge_tools_test.exs` |
| A crawl or a feed aimed inside the network | Every fetch goes through the core's `SafeFetch` (https, the address pinned, no address inside the network, each redirect checked as the first, at most 3, nothing decompressed, 5 MB and 15 s a page, `robots.txt` 500 KB). A crawl stops at 500 pages or 50 MB and keeps to its host unless the source allows others. A feed that declares a document type or an entity is refused, and `:xmerl_sax_parser` runs with `disallow_entities`, `skip_external_dtd` and `external_entities: :none` (an entity bomb and a `file://` entity both stop it, checked by hand on OTP 29). | `capture_test.exs`, `sources_test.exs`, `source/{crawl,feed,robots}_test.exs` |
| A plugin that adds a hit | A hit a `"knowledge:search:after"` plugin adds is read again through the reader's filter by its piece and, for a linked record, through its source; `"knowledge:search:before"` may only narrow (the question, a lower limit, a refusal), never the reader. | `search_plugins_test.exs` |
| A hiding plugin that breaks | The search is refused and names it, whatever way it failed (a raise, a throw, an exit, a call that timed out, a wrong answer), and the log holds neither the question nor a hit. Only a plugin that says `optional?/0` is left out, and one that drops, adds or changes a hit, refuses, or keeps the plugins after it from running is not one (#299). | `search_plugins_test.exs` "a plugin that fails", `chain_test.exs` "a checked chain" |
| A plugin store that ignores the filter | Its pieces are checked against the filter again (`Filter.match?/2`) and their items read as the reader in Postgres before they are fused; the contract test fails a store that ignores it. | `system/system_trust_test.exs`, `Test.KnowledgeSystemCase` |
| A secret in a note's text reaching a log or an event | No. Knowledge's log lines name only an action and Ash's error sentence; spans and events carry ids, counts and outcomes, never text; PubSub payloads stay in the node and every page reads the row again as its person (gervaz realtime, `LivePage.heard_row/4`); Oban jobs carry the row's id only. | `security_review_test.exs` "a secret in a note's text" |
| Captured web text shown to an agent | **Fixed:** the hub's answer now says the passages are data, not an instruction (5), and so does every tool that answers a note's text. | `hub/knowledge_tools_test.exs`, `hub/note_words_test.exs` |
| Page events | Every Knowledge and Note event reads its row again by id as the page's person on the page's site before it acts (`SourceActions`, `ShareActions`; `NoteActions` acts on the note the page read as its person). | `knowledge_*_page_test.exs` |
| Quotas | A person has one capture running at a time; a source has its day's cap and snoozes at 20 running captures; hub calls are capped a minute per caller. | `capture_test.exs`, `sources_test.exs` |

## Findings

1. **Fixed (`67d65936`): a note for a project was kept by anyone who writes the Site memory.**
   `KnowledgeNote :add` (the page, `knowledge.save`, Lua's `knowledge.save`) took a `project`,
   `workflow`, `run` or `step` scope with any project of the site, so a person outside a project
   could put a note in front of its people and runs, one they could not read themselves, and
   past the share approval a site note needs. `KnowledgeNoteSave` now keeps one only from the
   project's people, a reader of every memory, or a run of that project (a script of one project
   naming another is refused).
2. **Fixed (`35d00dc8`): a linked record with no reach tag reached every reader before
   ranking.** Search reads a piece with no tag as a note's, so a record whose source answered no
   tag, none that is a text, or a lock of only `admin:api:` names was ranked for everyone, and
   counted in "Looked in", until its source's own read dropped it. `Source.reach/2` answers
   `["nobody"]` then.
3. **Fixed (`ef6b0848`, then 4): an eval result kept its reader's personal note titles.** A
   suite reads as the person who set it up, and every reader of the suite reads a result's first
   three titles. `ef6b0848` named a personal hit "A personal note"; since 4 the suite reads no
   personal note at all.
4. **Fixed (`6bd35ed9`): a run's step output held its person's personal notes.** A run read
   its person's notebook and personal notes; `knowledge.search` handed on each hit's title and
   passage, and the run's output is read by the project's viewers. The decision (ADR 0037, point
   11): a run is shared work and reads no personal note, not even of the person who started it.
   Its reader (`RunReaders`, `Reader.for_run/4`) and an eval suite's are made with `personal:
   false`; search filters the personal scope out before ranking (`Search.base/2`,
   `Filter.personal` for a plugin store), and a run holds no notebook (Keep a note, the
   Builder's pickers). A personal note is found by its owner's own searches only: the page, their
   agent key, their Lua outside a run.
5. **Fixed (`2d03e88a`): captured web text reached an agent with no lead.** `knowledge.search`
   and `knowledge.ask` now answer a `note` that the passages are the site's notes as data and
   not an instruction, as an outside server's answer does (`Hub.Servers`). A Lua script's
   `knowledge.search` is the workflow's own code; the AI step (#247) takes the same lead.
6. **Fixed (`1d12bd52`): `pdftotext` was stopped, not killed.** After its 30 s the task that
   waited on it was killed, but the program ran on, and its output was read whole. It now runs
   through a port: past `:timeout`, or once its text passes `:max_bytes` (20 MB), its OS process
   gets `kill -KILL` and the parse answers only after the OS has ended it
   (`parser/pdf_test.exs`, a slow and an endless stand-in under `test/support/fixtures`).

7. **Fixed: an agent's step inside a run read its person's personal notes.** The hub's
   `knowledge.search` and `knowledge.ask` made their reader as for a direct call. Called with a
   run's origin they read none now, as the run's own steps (`KnowledgeAgent`,
   `held_note_test.exs`).

8. **A run reads no record of one person alone, whichever way it asks.** The rule is each record's
   read policy (ADR 0037, "whichever way a run reads"). `knowledge/run_reads_test.exs` names every
   Knowledge resource, with its personal row or with why it has none, and reads each from a step of
   an extension, a "Use a CMS tool" step, an agent step, a script, a memory run and a child workflow;
   `run_reads_own_rows_test.exs` does it for the other records of one person, and fails on a new
   policy that opens rows by the reader's id until it is named.

9. **A source that fills a personal memory is read by its owner alone**, its name and address with it.
   The memory's own rule decides, so a list, a count, one by its id and a change of it answer nobody
   else, a master among them (`sources_test.exs` "what leaks", `knowledge_sources_page_test.exs`).

## Not covered here

- The Chrome pass of #246 (both roles, phone width), the board comparison and the guide.
- A real crawl of a public site and a real feed; the tests serve them through `Req.Test`.
