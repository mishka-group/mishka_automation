# Handoff: Knowledge stage #235, sharing wider (2026-12-20)

The plan is #228 (`docs/knowledge.md`, "As built (#235)"; ADR 0037). This stage is on `master`.

## What is built

- **`KnowledgeShareRequest`** (`resources/knowledge_share_request.ex`), an AshStateMachine
  `open → approved | kept_narrow | taken_back`, with `origin` (`asked`, `kept`, `moved`, `held`),
  the place asked (`to_scope`, `to_memory_id`), who decides (`decider_id`, else anyone who may
  share), the answer, its reason and `look_again_at`. Undo (`KnowledgeShareUndo`, 10 minutes, only
  the person who answered) puts the note back and opens the request with a new card; the
  `:look_again` AshOban trigger opens an approved one again (`again + 1`).
- **The ladder and the words**: `Knowledge.Share` (targets, `options/4` never wider than asked,
  `narrow/3`, `reach/3`, events and telemetry). Hooks `knowledge:share:asked` /
  `knowledge:share:decided`; telemetry `[:mishka_cms, :automation_knowledge, :share, :asked |
  :decided]` with `site_id`, `from`, `to`, `answer`.
- **Kept narrow in the same transaction** (`KnowledgeNoteSave`): a site note by someone who may
  not share stays theirs alone (a run's stays its workflow's), a move to a wider memory asks
  instead of moving (`NoteMove`), a bot's or a workflow's note in a memory with `bot_notes_wait`
  waits held, and Capture's "site" asks the same way.
- **The card**: a `Wait` of purpose `:share` (`:open_share`, `Knowledge.ShareCard`, card class
  `share`), answered through the card's own `:answer` (`ShareAnswered`), so Decisions lists it
  too. `Checks.ShareCard` lets a person who may share answer it without the Decisions area;
  `MayAnswer` still checks its audience. The asker hears `automation:knowledge:share_answered`
  (a switch on Settings).
- **Approving** restamps the note's item and pieces in the answer's transaction
  (`KnowledgeNoteReach`, `KnowledgeItem :restamp`), so search follows with no index job.
- **Pages**: Knowledge's "Asking to be shared wider" (gervaz table, realtime, Approve with the
  Share window, Keep narrow asks for a reason, Take it back, each toast with Undo) and the
  Numbers' "waiting"; the note page's "Ask to share it wider", the "Asks to be shared" pill and
  the Sharing tab's history with "Waits for" and Take it back.
- **#241's leftovers**: a held note's banner says who kept it (a workflow, an agent or a person),
  that no search finds it yet, and gives a decider Approve and Keep narrow; its Source and
  "Added by" say the truth (`added_through: :workflow`, `added_in_run`). A run's "What it read"
  with more than one note opens Knowledge filtered to that run (`?run=`).
- **Test kit**: `Test.Knowledge.share_request/1` and `decide_share/4`.

## Tests

`knowledge/share_test.exs` (the ladder, doctests, writer-only site note, approve narrower and
never wider, Keep narrow and Undo, a non-sharer refused, a sharer without Decisions answers, take
back, a held bot note, the look-again trigger, the asker's notice, telemetry by message) and
`mishka_automation_web/knowledge_share_page_test.exs` (both roles, the windows, toasts, Undo, the
held banner, the run filter).

## Gotchas

- A note made by someone who may share goes straight in; only writers who may not share ask.
- A site admin of the page tests' case holds the share permission now
  (`Test.KnowledgePageCase`), else their site notes would be kept narrow.
- The host needs `mix ash.codegen` + `mix ash.migrate` for the new table (local only).
