# 2026-11-30: the run engine on Jido.Durable and AshOban

## Done (branch `feat/stage-0-ground-work`, all pushed)

- ADR 0004 replaces 0003: jizoku moved into Jido core, so `Jido.Durable` runs each piece and
  AshOban hosts it. A PoC on Jido main `14424fe4` proved a run waiting inside Jido dies on any
  Action code change (`:execution_definition_changed`), so a wait ends the piece.
- Jido pinned to `14424fe4`. `DurableRecord` (Ash-owned table, `Resources.Types.Bytes`) and
  `Engine` (one instance, started on first use).
- `Run`, `StepRun`, `Wait`; `Engine.Piece` (a piece is one step, id `run:step:visit:attempt`);
  `Engine.Advance` on the `Run :advance` trigger; retries as a retry `Wait`; `max_visits`,
  `max_steps`, error edges; `Wait :expire` trigger; cancel.
- Telemetry: `[:mishka_cms, :automation_advance]`, `[:mishka_cms, :automation_piece]`,
  `[:mishka_cms, :automation_wait, :opened | :ended]`.
- The `automation` queue: Automation declares `oban_queues: [automation: 10]`; core
  `BootHandler.extension_queues/2` (mishka-group/mishka_cms_core#167) adds it to the host's Oban
  config; the host calls it (mishka-group/mishka_cms#102, draft until core is released).

## Checks

- Automation `mix ci` green (134 tests). The PoC's results are in ADR 0004.
- Core: the hook's tests pass; locally its stylesheet tests time out and Dialyzer flags files the
  change does not touch (local toolchain and dep versions); GitHub CI on #167 is the check.

## Guessed

- A piece is one step: a Jido `Choice` runs one action, not a branch, so chains are a later
  speed-up (ADR 0004).
- Queue limit 10. Oban's Lifeline is global (30 minutes in the host), so a run whose node died
  waits up to that long.

## Next

- [ ] mishka_cms_core#167 and mishka_cms#102 stay open, unmerged and unreleased until Automation
      is finished (owner, 2026-11-30); development builds against the sibling checkouts
      (`mishka_dep` by path). Every further core or host change goes on their branch
      `feat/extension-oban-queues`, never a new branch.
- [ ] Raise Jido's cost per piece upstream (100 queries, about 0.5 s) and ask whether a waiting
      execution could resume on Action name and version: done when the answer is on #11.
- [ ] The host adds the `:ash_signals` compiler (see the signals handoff).

## Questions for the owner

- None.
