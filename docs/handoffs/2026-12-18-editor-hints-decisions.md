# Handoff: editor hints, Decisions fixes, and a line's path, name and colour (2026-12-18)

Lane C of the 2026-12-18 run, branch `lanec/editor-decisions` (worktree `../_auto_lane_c`),
cherry-picked onto `fix/hub-key-window` (PR #212). The builder half is on the sibling
`mishka_cms_builder` branch `feat/line-menu` (PR #86, head `f9d2ed3`): submenu choices, dots, a
text field with chips, a colour field, hex tones on the canvas, `:move_edge`, `{:ops, ops, label,
{:inspect, part, field}}` and the `siblings` assign of an edge label.

## Before

- A line could only become a loop through the + Loop form; the menu did not say why success and
  failure were missing out of a group with no step that can fail.
- A condition line was green like a success line.
- When this value and Choose a path showed empty pickers with no word when nothing earlier could
  be read; a pipe or a value loop could be added with no value.
- Opening a core template could rename its groups (a group and a step shared a key).
- The Connect Copy button said nothing on itself.
- Decisions: reminders and refusals rang in the bell's default tone; the empty pane was green
  before any card was answered; a settled icon slid; every answer toast was green; a level card's
  "what approving does" stayed after it was answered.
- Owner item 17: a drawn line could not be named Success or Reject, could not take another
  colour, two plain lines out of one group were refused with the Definition's sentence, and the
  order a run tries a group's lines in could not be seen or changed.

## Done

- One-press **Make it a loop** (`Hooks.PipeMenu`, the loop tone, Redo, 3 runs, no condition; a
  submenu of the earlier groups, the line's own group first; checked on a loop, disabled with a
  reason where the rules refuse a loop); one undo step; its toast mentions Edit settings.
- The hints, Condition's own blue, the value rule (`present(:value)`), template group keys, the
  Copied state (`LiveView.JS`), bell tones, the grey inbox pane, `mk-pop`, the answer tone, the
  level card's note and result line, and a seeded approvable level card.
- Item 17 (ADR 0032):
  - `MishkaAutomation.PipeColour` on `automation:pipe_colours`: Grey, Green, Red, Blue, Purple,
    Teal, Pink, and Amber kept for the loop. A colour of its own is any `#rrggbb`.
  - A pipe stores `tone` only when it is not its kind's (`Document` `drawn_tone/2`,
    `stored_tone/2`, `kept_tone/4`); `Document.recolour/4` is the one way to change it (menu dots,
    Custom colour…, the Pipe tab's Colour and Colour of its own).
  - The fresh line's menu leads with **What is this path?** (`PipeMenu.path_entries/0`): a name
    with Success, Reject and Otherwise (`Document.name_path/4`), the dots, Custom colour….
  - A second line out of a group is a condition line in a free colour (`Document` `path_edge/3`);
    a condition made with nothing in When opens the Pipe tab focused on
    `pipe-rule-<id>-form_rule` (`PipeRule.field_id/1`).
  - The badge reads "Otherwise" and numbers condition lines in run order at render, from the
    builder's `siblings` (`Nodes.pipe_label/1`, `Document.paths/2`).
  - The Pipe tab says "Checked 2 of 3 out of Start" with Move earlier and Move later
    (`Document.move_path/3`, the builder's `:move_edge`).
  - The draft refuses a second Otherwise line on one result and amber on a line forwards; the
    Audit warns of two paths named alike, condition paths with no Otherwise (a note) and a colour
    near amber. `groups.max_paths` (developer option, default no limit).
  - The always kind is called Otherwise everywhere a person reads it.
  - A loop back, and a pipe that holds a condition but names no kind, are not Otherwise lines
    (the seeded "Share a published post" and the together-group engine tests have both).

## Checks

- `test/mishka_automation/pipe_colour_test.exs` (17), `builder/pipe_rail_test.exs` (25),
  `pipe_kinds_test.exs`, `plugin_points_test.exs`, and the whole `test/mishka_automation_web/builder`
  with the plugin, draft, template and run-draft tests (2 failures not from this work: the two
  `assistant_connect_test` ones known since the line-menu handoff; and the `workflow_kind_test`
  limit flake in FRICTION). The whole `test/mishka_automation` folder: the six failures left are
  hub code of `fix/hub-key-window` and LiveView 1.2.18 (`mix deps.get` moves it there).
- format, `compile --warnings-as-errors` (dev and test), credo `--strict` on the touched files.
  The only warning is the core 0.0.9 `Tokenizer.finalize/4` one under the local LiveView 1.2.18
  lock (core#223); the lock is not committed.
- Live on a scratch host copy on port 4046, as a site admin: two lines out of Start named Success
  and Reject from the fresh menu, Teal from the Pipe tab, `#7a3cff` from Custom colour…, a third
  line drawn as "No condition yet" in blue and named, the badges numbered 1 and 2, Move earlier,
  undo, reload, Make it a loop and undo. Server log clean. The test workflow is archived.

## Gotchas

- A scratch host: `cp -cR` the host (APFS clone, no space), link `__extensions/mishka_automation`
  files to the worktree, link `../mishka_installer` next to the copy, start without `--name`.
- The line's menu toggles: a press on the chosen line's badge closes an open menu.
- The canvas's tones are atoms for the workflow's four (`:ok`) and strings for the rest
  (`"blue"`, `"#7a3cff"`).

## Next

- Done in `2026-12-18-editor-wave-fixes.md`: the toast's Edit settings, the Layers hex colour and the badge placement (builder PR #86).
- The `workflow_kind_test` flake (FRICTION, open).
