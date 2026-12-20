# Handoff: Knowledge stage #237, capture in five steps (2026-12-20)

The plan is #228 (`docs/knowledge.md`, "Sources", "Back-pressure"; ADR 0037). This stage is on
`master`.

## What is built

- **Capturing sources** on `"knowledge:sources"` (`Knowledge.Source`, `mode: :capture`, `kind`,
  `check/1`, `fetch/2`): `Source.Text`, `Source.ChatMessage`, `Source.Link` (core `SafeFetch`:
  https, pinned address, nothing inside the network, at most three redirects each checked, 5 MB,
  15 s, text/HTML/PDF; options under `config :mishka_automation, Source.Link, fetch: [...]`) and
  `Source.File` (the site's media library through core storage, up to 20 MB, PDF, Markdown, text,
  CSV, HTML).
- **The PDF parser** (`Parser.Pdf`, `pdftotext`; "PDF reading is not set up on this server." when
  the server has none).
- **One door**: `Knowledge.Capture.start/4` writes a `KnowledgeCapture` row; its job (`:run`, on
  `knowledge_index`) fetches once, parses, keeps the first lines, tags, adds the note to the
  person's notebook (held when it looks private) and asks. Each step is written on the row, so a
  page follows it by its broadcast. Span `[:mishka_cms, :automation_knowledge, :capture]`.
- **Where it belongs**: `Capture.place/4`: the project or one workflow (`KnowledgeNote :place`,
  only to a project memory the person may write), only them, or the whole site (kept theirs; the
  request waits for #235). `Capture.progress/1` counts the embedding for the fourth step.
- **The page**: Capture beside Find by meaning (`Web.Knowledge.CaptureSection`, gervaz forms
  `Page.CaptureForm` and `Page.CapturePlaceForm`, "Captured today" as a gervaz table on the
  capture's realtime). Add a note's Link and File kinds fetch at save
  (`Changes.KnowledgeNoteCapture`).
- **Fixes on the way**: a moved or placed note's kept pieces take its new memory and scope
  (`KnowledgePiece :restamp`); an approved held note indexes its private shapes.
- **Test kit**: `Test.Knowledge.capture!/4`, `run_captures!/0`, `serve_page/2` (Req.Test) and the
  suite's resolver; `Test.KnowledgeSourceCase` writes the contract test for a capturing source
  too (`assert_source/1`, `assert_capturing_source/1`, `assert_captured/3`).

## Tests

`knowledge/capture_test.exs` (links, redirects, sizes, PDF, held keys, places, files, Add a note,
telemetry), `knowledge/source/*_test.exs`, `knowledge/capturing_source_case_test.exs`,
`knowledge/parser/pdf_test.exs`, `knowledge_capture_page_test.exs` (both roles, the steps, the
toasts, the window, a reload, a reader), and `cross_site_test.exs` (a capture's offered memory and
workflow, `:place`).

## The host

`mishka_cms` needs the new table: `mix ash.codegen knowledge_capture < /dev/null` then
`mix ash.migrate`, and a restart of :4030 (the reloader does not recompile path deps).

## Open

- Sources that capture by themselves, and the section's "Add a source" (#238).
- The share request of "The whole site" (#235); model summaries and tags (#247).
- The first step is named Fetch until a capture starts (TODO.md, #237).

All in TODO.md and FRICTION.md (2026-12-20).
