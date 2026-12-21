# Handoff: Jido pinned to main `1173f0cc` (#218, 2026-12-21)

The first stage of Stage 2 (plan: the "Build plan (2026-12-21)" comment on #18). Next is #255
and #257 beside each other.

## What runs now

- `jido` main `1173f0cc` (the newest Jido 3 commit on 2026-12-21), `ash_jido` `release/v3`
  `d009f106`. `override: true` stays on `jido` with a `# TODO:` line: ash_jido pins `5dd9eb5c`.
- `mishka_cms_core` 0.0.10, `mishka_gervaz` 0.0.16, `mishka_cms_builder` 0.0.5, the newest on
  Hex; the lock is refreshed from Hex alone. `zoi` stays 0.19.0 (Jido asks `~> 0.19.0`).
- The engine's Jido namespace is `"mishka_automation/2"` (`engine.ex`): Jido main refuses a
  namespace an earlier Jido opened. Nothing else in the engine changed; no resource and no
  migration changed.
- No step type's settings and not `Engine.Step` fit `Jido.Joi.GuardedStruct`, so every Action
  schema stays `Jido.Joi.map()`. The list and the reasons: `docs/agents/jido.md`, "The pin".

## For the owner's host (:4030)

The host's own `mix.lock` still has the old Jido. After `git -C ../mishka_automation pull`:
`mix deps.update jido ash_jido` in `mishka_cms` (and the core, gervaz and builder if its lock is
older), then restart. No `ash.codegen` is needed. The dev database keeps about 248,000 records of
the old namespace in `mishka_automation_durable_records`; nothing reads or deletes them now. A
`mix dev_reset` clears them; deleting them by hand is the owner's call.

## Risk left

- A piece in flight while the host moves to the new Jido is not found under the new namespace,
  so its job starts it again: its step runs once more (a step with an outside effect sends its
  stable key, so a keyed service does nothing twice; an `:unsafe` one may repeat).
- GitHub Actions do not start (billing, `FRICTION.md` 2026-12-21), so CI has not run this commit.

## Gotchas

- Tests ran in a detached worktree under the session scratchpad, with no sibling repos beside
  it (`FRICTION.md` 2026-12-21, the worktree way); the main checkout's gitignored migrations still
  stop `ash.setup` there.
- `mix hex.outdated --all` cannot run in the main checkout (the siblings win; it needs the Hex
  packages fetched).
