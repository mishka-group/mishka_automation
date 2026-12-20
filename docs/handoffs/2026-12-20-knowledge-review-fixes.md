# Handoff: Knowledge review fixes for sharing, capture and evals (2026-12-20)

The plan is #228 (stages #235, #237, #242). These fixes are on `master`, plus two commits on core PR #228
(`feat/agent-panel-parity`).

## What changed

- **Sharing history and the open request** read the share requests with the viewer as `actor:`
  (`NotePage.sharing/2`, `open_share/2`), so `People.names/3` names a master to that master. The
  read's reach stays the same (`authorize?: false`).
- **Ask to share it wider** shows only when a wider place exists (`KnowledgePage.may_ask?/1` asks
  `ShareForms.ask_options/1`, which reuses the note's loaded memory). The Sharing tab follows the
  head's `share` part (`may_ask?` in the page context), so it asks nothing on each render.
- **Undo on the Sharing tab**: an approved or kept-narrow line has Undo for the person who answered,
  for `KnowledgeShareUndo.undo_seconds/0` (`knowledge_share_undo` in `ShareActions`).
- **A request answered meanwhile** (a second tab) is refused "Someone already answered this
  request." with what was decided (`ShareForms.answer/3`).
- **The note page's "not here" view draws its toasts**, so Undo of someone else's note says what
  it did even when the note leaves the viewer's reach.
- **Capture**: `:placed` and the new `:cancel` only write while the capture asks (`filter`), so a
  second press on a stale page is `{:error, :answered}` and the page shows nothing twice. Cancel
  (a small link, the board has none) ends the capture `:cancelled` and archives its note.
- **Eval case form** names a picked note the reader can't read "A note you can't read".
- **Core**: the media library takes `.md` and `.markdown` as text (`FileSignature` `:text`, served
  `text/markdown` with `nosniff`); `safe_fetch_test.exs` covers `2130706433`, `0x7f000001`,
  `127.1`.

## Open

- `cross_site_test.exs` fails on master for eval and source actions that are not in its lists
  (another lane's).
