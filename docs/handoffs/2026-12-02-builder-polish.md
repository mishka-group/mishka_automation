# 2026-12-02: the two branches together, the builder polished, a run's time limit as a setting

Branch `feat/stage-0-ground-work`. `feat/automation-builder` is merged into it (merge commit
`a647d56`, no rebase); its worktree is removed, the remote branch kept. Read
`2026-12-01-engine-branches.md` and `2026-12-01-workflow-builder-parts.md` first.

## Done

| Item | Automation | Builder (`feat/editor-kinds`, PR #44) | Core (`feat/extension-oban-queues`) |
|---|---|---|---|
| Toasts | `Builder.Parts.say/3` in every form and rail tab; a toolbar form closes its window | `KindHost.flash/2`, `close_window/0` | |
| Trigger | `Builder.TriggerPart`: node `"trigger"` first in the first group, the draft's `trigger`, never a step; Triggers tiles (`pick: false`) set it; Step tab sets it up | a `pick: false` entry is made at once; `new_node/3` may answer `{:ops, ops, label}` | `Kind.Document.new_node/3` doc and spec |
| Address | `selection_params node: "step", container: "group"`; `Routes.builder_path(id, step:)` | `KindHost` reads and writes the kind's names | `editor` `selection_params` |
| Hold after a reload | | the same actor takes its hold back (`:kind_hold_yield`, `Hold.yield/2`); the old tab watches with "Edit here" | |
| Look | `chrome` 292 px, window 620/20, `edge_colours` amber loop; rail forms in the same box | library width, window box and edge colours from the kind; tile names wrap | `chrome` section, `graph` `edge_colours` |
| Time | | `PbLocalTime` hook on "Saved · time" and the page editor's draft chip | |
| Phone | the design's sentence (#78) | notice below 560 px | `chrome` `narrow_notice` |
| Run limit (owner, item 8) | `Plugins.AutomationSettings` (`automation.runs.max_seconds`, `automation.runs.count_waiting`), `Defaults.runs` and `run_limit/2`, `Run.waiting_counts`, `Run :spare_waiting`, the workflow's own field beside its trigger (`Builder.RunLimit`) | | |

Precedence of the run limit: the workflow's `limits.max_run_seconds`, the site's setting (or
every site's), the app config `runs:`, one day; `0` is no limit at every level. With
`count_waiting` off (the default) a person's card is not capped by the run's limit, and when it
ends the run's `deadline_at` moves by the time it waited (`EmitWaitEnded`, after the wake, in the
lock order). A branch now keeps only its gate's and its parent's limit; the run's is read live.

## Checks

- Automation `mix ci`; builder targeted tests and the JS suite; core `kind_test.exs`.
- The check database `mishka_cms_automation_check` was migrated through the main host
  (`mishka_cms`, `DB_NAME=… mix ash.codegen check && mix ash.migrate`), its local migrations.
- Chrome on `mishka_cms_builder_host`, port 4014; screenshots in the session scratchpad
  `screens/polish-*`.

## Not done, or open

- [ ] Builder gate, not from these changes: sobelow flags 8 low-confidence findings in
      `canvas_live.ex` and `builder_live.ex` (the skips are older than those lines), dialyzer
      warns 14 times in `builder_live.ex` and `panels.ex`, and `user_delete_live_test.exs` fails
      twice (the core's Users table has no Delete in that row).
- [ ] The trigger has no rail chips beyond Setup and the run limit (no Logs; it never runs).
- [ ] A dialyzer PLT does not see a path dependency change; rebuild it (`rm _build/test/dialyxir_*`)
      after the builder or the core moves.
