# 2026-12-05: visual workflow editor 2

PRs, merged together: Automation #93 (`feat/visual-editor-2`), builder #48 (`feat/workflow-editor-2`),
core #169 (`feat/editor-2-core`), host #104 (`feat/editor-2-host`), gervaz #57
(`fix/upload-after-refused-save`). Automation and builder CI stay red until core and gervaz are
released: they use core's new `code` editor DSL (`MishkaCmsCore.Builder.Kind.Dsl`) and gervaz's
`nested_field` `visible` function.

## What the editor does now

| Area | Behaviour | Where |
|---|---|---|
| Layout | a workflow flows down (`direction(:down)`): Tidy up puts Start on top, a branch's targets side by side under it, a join centred under them | Automation `builder/workflow_kind.ex`, builder `Graph.Layout` |
| Pipes | two lines at one port share a grey trunk, then split in their own colour and badge | builder `route.ex` (`trunked/3`) |
| Routes by hand | drag a line's bend or its end (to another port or card); "Reset the route" forgets it; kept in the pipe's `route` | builder `graph_canvas.ex`, `reroute.js`; Automation `Workflow.Draft` |
| Rename | opens the name field in place at once | builder `tree.js` `renameFrom`, Automation `Parts.rename/0` |
| Runs | a run starts where the trigger group's pipe leads, its condition checked first | Automation engine (V3) |
| Owner picker | a gervaz combobox with search and pages; a master sees every site's accounts | Automation workflow page, core `User :picker_read` |

## Checked

Owner's hand-test bugs 1–30, N1–N2, V1–V7, M1–M4: fixed, each with a test, and V4–V7/M1–M4 walked in
Chrome on the design shape (Start → Decide → Publish / Send back → Learn).

## Left

- Release gervaz and core, then bump them in builder, Automation and host so their CI goes green.
- A group cannot be dragged past x = 0 on the canvas (a clamp); after a reload the canvas can show
  empty until Fit. Check both with the owner.
- The Insider section of `AGENTS.md`, after its trial.
