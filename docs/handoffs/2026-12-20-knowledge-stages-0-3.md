# Handoff: Knowledge stages 0 to 3 (2026-12-20)

The plan is #228 (`docs/knowledge.md`, ADR 0037). This lane builds its first four stages in order,
each pushed to `master` when its tests pass: #229 (ground work), #230 (data), #231 (index), #232
(search).

## Stage 0, #229: done

- pgvector is installed through the host's repo: Automation declares
  `postgres_extensions: [MishkaAutomation.Knowledge.Pgvector]` in its application env, and a
  host's `installed_extensions/0` adds what every extension declares
  (`MishkaCmsCore.Runtime.Handlers.BootHandler.postgres_extensions/2`, core PR #228). The host
  side is on mishka_cms PR #123 (`MishkaCms.Repo`, `MishkaCms.PostgrexTypes`); it needs core's
  next release before the host compiles against Hex.
- What `mix ash.codegen` writes for the pieces and vectors is proven by
  `test/mishka_automation/knowledge/spike_test.exs` (tag `:spike`) on a scratch resource
  (`test/support/knowledge_spike.ex`), and written in `docs/agents/ash.md`, "Knowledge's
  tables". ADR 0037 point 6 holds, with two costs: the key is (`id`, `site_id`), and AshPostgres
  can neither upsert on a partitioned table nor name a taken key, so only the system writes
  pieces, by their hashes.
- CI's Postgres is `pgvector/pgvector:1.0.0-pg18`. This Mac has pgvector 0.8.7 in Postgres.app.

## Gotchas

- GitHub Actions did not start (billing), so nothing here has been seen on CI (`FRICTION.md`).
- A lane runs its tests in its own worktree with `MIX_TEST_PARTITION`; the gitignored schema is
  made fresh with `mix ash.codegen setup` there.
- Postgrex has no `tsquery` or `halfvec` type: pass text to `to_tsquery`, a vector as
  `?::vector::halfvec(N)`.
