# Knowledge board check (#228)

Every element of the design boards Knowledge and Note (`develop/mishka_automation_design/kit2/pages/Knowledge.page`, `Note.page`), plus the Settings section the Knowledge board's built-in drawer opens. Each one was pressed in the browser on http://localhost:4030 as a master, and as a site admin in a second tab, on 2026-12-20.

**State before** is one of these:

- **works**: real data, it does what it says;
- **static**: looks right but does nothing, or shows a fixed sentence;
- **missing**: not on the page;
- **later**: needs a later stage.

| Count | works | static | missing | later |
|---|---|---|---|---|
| Before | 45 | 5 | 10 | 0 |
| After | 58 | 0 | 0 | 2, each shown honestly |

## Knowledge board

| Element | Board | State before | What was done | Test |
|---|---|---|---|---|
| Live pill | Knowledge | works | — | `knowledge_page_test.exs` |
| Evals: N of M pass button | Knowledge | static (read once) | Follows each eval run live (`Topics.eval_runs/1`) | `eval_suite_page_test.exs` |
| Add a source, Add a note | Knowledge | works | — | `knowledge_sources_page_test.exs`, `knowledge_page_test.exs` |
| KPI Notes in N scopes | Knowledge | works | — | `knowledge_page_test.exs` |
| KPI Pieces, x% embedded or full text only | Knowledge | works | — | `knowledge_built_in_drawer_test.exs` |
| KPI Searches today, usual time | Knowledge | works | — | `knowledge_page_test.exs` |
| KPI Found something % | Knowledge | works | — | `knowledge_page_test.exs` |
| KPI Asking to be shared, helper line | Knowledge | works | — | `knowledge_share_page_test.exs` |
| Site picker or badge | Knowledge | works | — | `knowledge_site_admin_day_test.exs` |
| Memory cards (scope, count, readers) | Knowledge | works | — | `knowledge_page_test.exs` |
| Add a memory: name, kind, project, system, writers, bot wait, keep | Knowledge | works | — | `knowledge_page_test.exs` |
| Add a memory: Model for embeddings | Knowledge | missing | Names the site's model, set in Settings; read only | `knowledge_page_test.exs` |
| Add a memory: "A smaller one" model | Knowledge | missing | **later** (#236: a space per memory); the field says so | — |
| System chips (built in, docs, plugins) | Knowledge | works | — | `knowledge_page_plugin_test.exs` |
| Built-in drawer: chips (notes, pieces) | Knowledge | missing | Counted from the site's rows | `knowledge_built_in_drawer_test.exs` |
| Built-in drawer: How it keeps a note | Knowledge | works | — | `knowledge_built_in_drawer_test.exs` |
| Built-in drawer: Model, Embedded, Waiting | Knowledge | missing | Live as batches embed | `knowledge_built_in_drawer_test.exs` |
| Built-in drawer: Usual search time | Knowledge | works | It printed "usual time" twice; now only "29 ms" | `knowledge_built_in_drawer_test.exs` |
| Built-in drawer: Size | Knowledge | missing | Text bytes plus vectors (`Numbers.size/3`) | `knowledge_built_in_drawer_test.exs` |
| Built-in drawer: Waiting or failed, Try again, Skip | Knowledge | works | — | `knowledge_store_page_test.exs` |
| Built-in drawer: Close, Open its settings | Knowledge | missing | Settings, Knowledge | `knowledge_built_in_drawer_test.exs` |
| Docs and plugin drawers | Knowledge | works | — | `knowledge_linked_page_test.exs` |
| Capture: Link, Pasted text, File, Chat message | Knowledge | works | — | `knowledge_capture_page_test.exs` |
| Capture: input, Save, error | Knowledge | works | — | `knowledge_capture_page_test.exs` |
| Capture: 5 steps (Read, Summarize, Tag, Embed, Ask where) | Knowledge | works | with no model the first lines and the source's tags, with one its summary and tags (#312) | `knowledge_capture_page_test.exs`, `scenarios/knowledge_captured_by_model_test.exs` |
| Capture: Ask where it belongs, places | Knowledge | works | — | `knowledge_capture_page_test.exs` |
| Captured today | Knowledge | works | — | `knowledge_capture_page_test.exs` |
| Sources list, switch, drawer, Run it now, Remove + Undo | Knowledge | works | — | `knowledge_sources_page_test.exs`, `scenarios/knowledge_feed_test.exs` |
| Add a source: feed, crawl, folder | Knowledge | works | a memory follows one address once (identities `one_address`, `one_folder`, removed sources aside): "This memory already follows that address." | `knowledge_sources_page_test.exs`, `sources_test.exs` |
| Add a source: A chat room card | Knowledge | missing | **later** (#46: a channel plugin); the form says so | `knowledge_sources_page_test.exs` |
| Find by meaning: input, ms, legend | Knowledge | works | while no space is live it reads "Find a note", "By words until a model for embeddings is on", with no legend; each hit's score says "match" (match strength) | `knowledge_page_test.exs` |
| Looked in path (step to site) | Knowledge | works | — | `scenarios/knowledge_workflow_test.exs` |
| Results, empty with tries, knowledge.search link | Knowledge | works | — | `knowledge_page_test.exs` |
| Scopes rings, filter by ring | Knowledge | works | — | `knowledge_page_test.exs` |
| Nothing is overwritten trail | Knowledge | works | — | `knowledge_note_page_test.exs` |
| Notes cards, spark "found, 14 days" | Knowledge | works | — | `knowledge_page_test.exs` |
| Notes kind tabs with counts, filter chip, empty, more, at end | Knowledge | works | — | `knowledge_page_test.exs` |
| Asking to be shared wider: Lessons, count, Approve, Keep narrow, empty | Knowledge | works | a note no project holds offers the asker's projects too, each a move to that project's memory; never another site's | `knowledge_share_page_test.exs`, `share_test.exs` |
| Asking to be shared wider: "Reviewer said: …", its run, Workflow to "All Content workflows" | Knowledge | works | a lesson is made by a rejection with "Keep this as a lesson" (#315) | `knowledge/lesson_test.exs`, `scenarios/knowledge_lesson_test.exs` |
| Read by runs today | Knowledge | works | — | `scenarios/knowledge_workflow_test.exs` |

## Note board

| Element | Board | State before | What was done | Test |
|---|---|---|---|---|
| Head: title, state pill, chips | Note | works | — | `knowledge_note_page_test.exs` |
| Edit (new version) | Note | works | the board has no Text field; Edit adds one (FRICTION 2026-12-20), and only a changed text is cut again | `knowledge_note_page_test.exs` |
| Ask to share it wider | Note | works | — | `knowledge_share_page_test.exs` |
| Mark old / Mark fresh | Note | works | — | `knowledge_note_page_test.exs` |
| Move | Note | works | — | `knowledge_note_page_test.exs` |
| Archive / Bring back | Note | works | — | `knowledge_note_page_test.exs` |
| Banners (replaced, share asked) | Note | works | — | `knowledge_note_page_test.exs` |
| Stat Read in | Note | works | — | `knowledge_note_page_test.exs` |
| Stat Found N times in 14 days | Note | works | — | `knowledge_note_page_test.exs` |
| Stat Pieces "all embedded" | Note | static ("full text only") | Real: all embedded, N wait, full text only, being cut again | `knowledge_note_page_test.exs` |
| Stat Usual place | Note | works | — | `knowledge_note_page_test.exs` |
| Text tab: What was kept, About it | Note | works | — | `knowledge_note_page_test.exs` |
| Text tab: Its pieces table | Note | static (a list read once) | A gervaz table (`KnowledgePieceAdmin`), paged, live | `knowledge_note_page_test.exs` |
| Its pieces: Embedded done / embedding | Note | static ("full text") | Each piece's own state, live as its batch embeds | `knowledge_note_page_test.exs` |
| Its pieces foot: Model for embeddings | Note | static ("none is set") | Names the live model, links to Settings | `knowledge_note_page_test.exs` |
| Versions tab, version drawer | Note | works | a version whose text equals the one before says "Text unchanged" | `knowledge_note_page_test.exs` |
| Used by runs tab | Note | works | — | `scenarios/knowledge_workflow_test.exs` |
| Sharing tab: Who can find it, history, Take it back | Note | works | — | `knowledge_share_page_test.exs` |

## Settings, Knowledge (opened from the built-in drawer)

No board draws this section, so it uses the look of the other Settings parts.

| Element | Board | State before | What was done | Test |
|---|---|---|---|---|
| Knowledge part in the Settings menu | Knowledge drawer | missing | Order 58, counted 1 when the site searches by meaning | `settings_knowledge_test.exs` |
| Model for embeddings: pick, See what it costs, Start (asks), live share, Turn off / Stop building (asks) | Knowledge drawer | works | `EmbeddingForm` + `KnowledgeSpace :start`; follows the spaces live; the model picked again stays picked (gervaz [#79](https://github.com/mishka-group/mishka_gervaz/pull/79)) | `settings_knowledge_test.exs` |
| Reranker: pick, save, Turn off (asks) | Knowledge drawer | missing | `RerankerForm` + `Reranker.pick/3`, `off/2` | `settings_knowledge_test.exs` |

## Measured against the boards at 1440x900 (2026-12-20)

Each board (http://localhost:4388/#Knowledge, #Note) and its page on :4030 were opened in the same
1440x900 headless Chromium, and the same elements measured with `getBoundingClientRect` and
computed styles: every section card (its place from the title, width, padding, corner, border,
title size, weight and font), the head buttons and the segment and tab controls (height, font
size and weight, corner, padding), and the number cards (width, height, corner, padding).

| Page | Values compared | Differences above 1 px, before | After |
|---|---|---|---|
| Knowledge | 95 | 8: section titles in Manrope, not Space Grotesk; Add a source a primary button (17 px padding) | 0 |
| Note | 74 | 9: section titles' font; Archive 15 px padding against 13; tabs 42.5 px against 41; the four numbers 98 px against 95 | 0 |

Fixed in `fix(knowledge): the section titles ... Space Grotesk`, `fix(knowledge): Add a source and
Archive are the boards' outlined buttons ...` and, for the tabs every record page shares,
mishka-group/mishka_cms_core#228 (`leading-[normal]`, a flat count). Heights that follow real
data (a list's length, a title's lines) are not compared; "Find by meaning" is "Find a note"
while no model for embeddings is on, by design.

## What waits on a later stage

Each of these is shown honestly in the UI, and has a TODO.md line with its issue:

- **#236:** a memory with a model of its own ("A smaller one"). It needs an embedding space per memory.
- **#46:** a chat room source. It needs a chat channel plugin.

The dev seed workflow "Knowledge check" (`dev_samples_test.exs`) runs a search, a capture and an eval in one run.
