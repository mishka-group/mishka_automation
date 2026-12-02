# 2026-12-02: the visual editor's arrows, layout and drags, Automation's part (Track A)

Branch `feat/stage-0-ground-work`. The plan is the editor arrows plan (sections 4.5 and 5, Track
A); the builder side is in the builder's `docs/handoffs/2026-12-02-editor-wave-0-1.md`. Read that
first: the Scene, the router and layout callbacks, `new_edge/4` and the canvas events.

## Done

| Step | Commit | What the code now does |
|---|---|---|
| A2 | `4ec6d25` | a draft is tidied on its first load only (`metadata.placed`); places clamped to the stage |
| fix | `158756c`, `bf25436` | the builder 500 when a group's key is a step's id: such a group opens under `<key>_group` (its steps and pipes follow; the next save writes it); any other id clash (a step called `trigger`) says so in a sentence instead of a 500. The draft itself still allows a group keyed like its step: drafts written in code do it (one group per step), and 35 engine tests rely on it, so a draft-level refusal was tried and taken back |
| A3 | `6c124fa` | a pipe keeps its edge id for the session and across a save (`metadata.pipe_ids`); a draft problem on a pipe's place is pinned on the edge at that place |
| A4 | `f02a166` | `WorkflowKind`: `ports sides: [:left, :right, :top, :bottom], anchor: :header`, `edge corner: 2` |
| A1 | `83351c6`, `9724a65` | `Document.new_edge/4`: forwards a plain pipe; back to a group the run has passed, `{:window, FormWindow.AddLoop}` started on the line's two groups (the window's `params`); to itself or a nested group, the rule's sentence. `check/3` refuses an edge to or from a nested group. LiveView test through the builder's `graph_connect` and `graph_connect_start` (`connect_test.exs`) |

## Contracts other tracks rely on

- `Document.new_edge(from, to, document, ctx)`:
  - `{:ok, %{"from", "to", "tone" => "plain"}}` when no pipe leads from `to` back to `from`;
  - `{:window, MishkaAutomationWeb.Builder.FormWindow.AddLoop}` when one does (the new pipe would
    close a loop, and every loop needs a cap the admin picks, plan Q11);
  - `{:error, sentence}` for the same group ("A pipe goes to another group. For the same group, add
    a loop.") and for a group inside a group.
- `FormWindow` reads the window's `params` assign (`%{from: from, to: to}`, which the builder's
  `graph_connect` hands a `{:window, module}` answer, builder `c04c305`/`9a9ba24`) and starts the
  pipe and loop forms on those two groups. Opened from the toolbar it has no `params` and starts
  on the chosen group, as before.
- `check(%{kind: :add_edge, item: item}, ...)` is the dry check a connection drag may call per
  card (plan T21): a nested group answers `{:error, _}`, so the canvas dulls it.
- Draft `metadata`: `"placed" => true` and `"pipe_ids" => [edge id, ...]` in the pipes' order.
  Anything else in `metadata` rides through untouched.

## Why corner 2, not the plan's 6

The design (`develop/mishka_automation_design/site`, Editor page) draws a pipe as 3 px spans with
2 px rounding, so its bends are nearly square. The design is the spec for the look; the router's
`corner` option is the only thing that changes.

## Checks

- `MIX_TEST_PARTITION=_eda mix ci` on `wt/builder-arrows`: green, 512 tests (before the
  connect test); `connect_test.exs` 4 passed against builder `023a179` (H1–H5). `mix ci` on the
  merge into `feat/stage-0-ground-work` (partition `_edam`): see the report.
- Chrome on port 4033 (host worktree `mishka_cms_eda`, DB `mishka_cms_automation_eda`, site host
  `eda.localhost`), as master; screenshots `scratchpad/screens/ed2-a-*.jpg`:
  - A3/E19: a pipe added by "+ Condition" (`ephx-…`), the first pipe removed, reload: the same id
    and the same `d`; the draft's `metadata.pipe_ids` holds it.
  - the 500: a draft whose group `call` holds step `call` opens with the group `call_group`; a
    draft with a step called `trigger` sends the admin back with the sentence, no 500.
  - A1: Call's port dragged back onto Pause opens "Add a loop" on Call → Pause, and the loop is
    added; Pause's port onto Pause says "A pipe goes to another group. For the same group, add a
    loop." (E23); Call's port onto a new group makes a plain pipe, chosen.
  - A4: the side ports sit on the header line (port y = card top + 23).

## Not done, or open

- [ ] Arrows still use the old three-shape router until Track R lands: a side pipe is drawn from
      the card's middle, a loop back runs through the card, two pipes between the same groups
      overlap. `ports anchor: :header` and `edge corner: 2` take effect when R reads them.
- [ ] E21 (a nested group dulled while connecting) is covered by `check/3` and its unit test, not
      walked in Chrome.
- [ ] The builder's Publish still runs the unchecked `:publish` (`Builder.Publishing`). Track C's
      checked `:go_live` is on `feat/wf-c-workflow-rebased`, not merged into
      `feat/stage-0-ground-work`; switch `Publishing.run(:publish, ...)` to it once it is.
