# Handoff: illustrated workflow builder guide (2026-12-10)

Branch `fix/loop-revisits-together-group`, PR mishka-group/mishka_automation#125 (open, owner merges). One commit, not pushed.

## What it is

`docs/artifacts/workflow-builder-guide/index.html`: one self-contained page (inline CSS, light and dark) with 78 screenshots in `images/` (webp, about 2 MB). It covers the layout, every Library item, groups, pipes and loops, Lua, the "Lua demo: score and retry" walkthrough with two sandbox runs, and the top bar. `docs/artifacts/README.md` says what the folder is. `docs/INDEX.md` lists it. `REUSE.toml` covers the webp files.

## To know

- Screenshots come from the dev site at `localhost:4030`: the demo workflow (read only) and a scratch workflow "Builder guide scratch". Retaking one means redoing it by hand in the browser.
- The guide's "Known gaps" section holds what does not match: the Chat message tile says "By hand" (no chat trigger type is registered), Done when has six names and no `approved` or `skipped`, no form edits a workflow's `inputs` (Code view or a template only), the Assistant tab is an empty state, and a few smaller ones.
- Not photographed: the Lua autocomplete popup, Tidy up, Hide the latest run.
- `reuse lint` was not run (the tool is not installed on this Mac); the webp annotation is the one check to watch in CI.
