# Handoff: the editor wave's and the hub's checked findings (2026-12-18)

Branch `fix/hub-key-window`, PR #212, with mishka_cms_builder PR #86 (`feat/line-menu`) for the
builder's part. The main checkout's unstaged `mix.lock` is the owner's and stays out of commits.

## Done here

- **Level card toasts** (`Decisions.Card.answered_text/2` takes the card): a level card says
  "Approved. The workflow is raised to level N." or "Refused. It stays at level N, and the reason
  is in the ledger.", never that a run goes on or stopped. Callers: `decisions/index.ex`
  (`rejected_text/1`), `runs/show.ex`.
- **Disabled Approve says why** (`Workflow.Trust.approve_text/1`): `Add "Scope, and what stays
  out" … to approve.` under the buttons (`chosen-approve-why`, `aria-describedby`) and on the
  phone button's title.
- **Pipe name** (`Builder.PipeSetup`, `UIAdapter.text_input/1` with `extra: %{saves: :on_leave}`):
  sent on blur or Enter only (Enter dispatches `blur`), `maxlength` 28, a longer one refused with
  "At most 28 characters.", never cut on the server.
- **Server rows** (`Hub.Page.Facts.servers/2` `elsewhere`, `ServerCells.elsewhere_text/1`,
  `tools_title/2`): a server's tools another built-in MCP holds are named under its count ("6 in
  My account"); on All sites a tool some active site's rules keep for a person counts as a
  person's, not off.
- **Call drawer**: no Took row for a call refused before it ran (`Calls.took_row/1`).
- **Pause and Resume** read the MCP fresh (`Actions.mcp_act/3`): a second press, or one in another
  tab, does nothing, with no error toast or log.
- **Keys list**: a stream row is always one `<div>` of its id (`Templates.HubClientRows`), so a
  revoked key replaces its live row in the browser (FRICTION 2026-12-18).
- **Make it a loop** gives the new loop its id (`Document.loop_back/4` answers `id`), and its toast
  has Edit settings beside Undo (`KindHost.flash/3` `action:`, builder PR #86), which chooses the
  loop and opens its settings. The three Editor TODO lines are gone.

## Checks

Tests ran in the scratch worktree `../_auto_fix_e` (`MIX_TEST_PARTITION=_e`, `mix ash.codegen ci`,
one of the two ignored `Setup` migrations renamed there only), each new test red on the code
before. Format, `compile --warnings-as-errors` (dev and test), credo `--strict` on the touched
files. The PR's CI did not start (account billing, FRICTION 2026-12-18).

## Next

- A paste past 28 characters is cut by the browser's `maxlength` before the server sees it; only
  typing is refused with the sentence.
- The owner tests the PR.
