# 2026-12-01: the draft has groups and pipes, and compiles to steps and edges

Builder plan step 17 (#33's "the graph gains groups"). Branch `feat/stage-0-ground-work`.

## Done

- `MishkaAutomation.Workflow.Draft` (`lib/mishka_automation/workflow/draft.ex`) is what a
  workflow's `draft` holds: `groups` (key, name, mode `in_order | together | for_each`, x, y,
  note, `rules.items`), `steps` (a `Workflow.Step` with `group`) and `pipes` (from, to, `on`,
  label, tone, `condition %{value, is, compared_with}`, `max_visits` 1–5). Meta, trigger, inputs,
  limits and metadata pass through to the Definition.
- `Draft.compile/1` gives the attrs `Definition.builder/1` takes: in order is a chain on each
  step's first outcome; together is `fan_out` → every step → `join`; for each is `for_each` → the
  chain → `join`. A pipe with a condition compiles to a `condition` step; one group's pipes on
  one `on` are tried in order, and a plain pipe is the fallback. Compiled steps and edges carry
  `group` or `pipe`.
- `Draft.definition/1` compiles and then builds, and moves each Definition error to its group,
  step or pipe. `Changes.Draft.problems/1`, `Changes.Publish` and `Changes.StartRun` (a sandbox
  draft) go through it. `draft_problems` now carry `group`, `step` or `pipe`; `edge` is gone.
- `Definition` keeps `groups` and `pipes` beside its steps and edges (Q2), so a `Version` stores
  them in its JSON. There is no new column, so there is no migration (`mix ash.codegen` produced
  only the core's own pending changes for the gitignored suite database). `Draft.of/1` turns a
  definition back into its draft; publish and restore put that draft on the workflow.
- New core step types `fan_out`, `for_each` (`items` path) and `join`, which are also #33's Logic
  tiles. A Definition lets only a `fan_out` lead one outcome to several places.
- `VersionCounts` counts only the steps a person made (`Draft.made?/1`: compiled ids hold `__`,
  which a person's step id may not).

## Design changes, and why

- **The engine refuses `fan_out` and `for_each`.** `Engine.Advance` fails the run with a clear
  error at such a step. The engine runs one step at a time (#12 is not built), so following one
  edge would quietly drop branches, or run the items' steps once. FRICTION row added.
- **Modes, tones and `is` are strings** (`"in_order"`), not atoms, because the draft lives in a
  JSON column and has to read back unchanged.
- **The `for_each` list is `rules.items` on the group.** #33 has no field for it, and the group's
  rules are where a whole-group setting belongs. The other #33 group rules (level, budget, on
  failure) come with the GroupRail (step 22).
- **`is` uses the condition step's operator names** (`eq neq lt gt contains empty`), so a pipe's
  condition is a `condition` rule as it is.

## Checks

- `test/mishka_automation/workflow/draft_test.exs` (14, async): each mode compiles; pipe chains,
  fallback and loop cap; a Definition error names its group, step or pipe; a draft survives
  dump → JSON → builder, and `of/1` gives it back.
- `workflow_test.exs`: publishing stores groups and pipes on the Version and gives the draft
  back. `advance_test.exs`: a `together` group fails the run and runs no step.
- The existing tests' drafts now put their steps in a group. The advance tests give each step its
  own group, so every old edge is a pipe.
- `mix ci` green (185 tests). `reuse lint` passes. Hex needed an empty `HEX_HOME` (FRICTION).

## Next

- [ ] Step 18: `Builder.Document` loads and saves this draft; `check/3` can reuse `Draft.builder/1`'s errors.
- [ ] #12: run `fan_out` / `for_each` / `join` in the engine, then remove the refusal in `Engine.Advance`.
- [ ] Locate the "A loop has no limit" error on a pipe (today it has no place).

## Questions for the owner

- Is refusing together and for-each groups at run time right until #12, or should publishing
  refuse them instead?
