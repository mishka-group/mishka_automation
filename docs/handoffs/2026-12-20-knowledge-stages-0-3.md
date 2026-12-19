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

## Stage 1, #230: done

- Three resources: `KnowledgeMemory`, `KnowledgeNote` (AshStateMachine, AshArchival, two AshOban
  triggers: `:mark_old` at the end date, `:purge` 90 days after archiving) and
  `KnowledgeNoteVersion`. Every add and edit goes through
  `MishkaAutomation.Resources.Changes.KnowledgeNoteSave` (version, scope ids, the checks).
- Who reads is one filter check, `MishkaAutomation.Resources.Checks.KnowledgeReach` (memory,
  note scope, version through its note); writers are the memory's kind and, for a project's,
  `writer_roles`. A master and an `automation:*` holder read everything but another person's
  notebook and personal notes. Stage 3's search filters with the same rule.
- The three memories: Site memory on `Provision.install` (`Knowledge.site_memory/1`), a
  project's memory on the `:project_made` signal in the project's own create
  (`MishkaAutomation.Knowledge.Signals`), a notebook on a person's first personal note.
- The plugin point is `"knowledge:note:before_save"` (`MishkaAutomation.Knowledge.BeforeSave`):
  hold or refuse; a plugin that raises or cannot run holds. A hub call (shared context `hub`) is
  an agent's note and waits while the memory's `bot_notes_wait` is on.
- Permissions: `admin:{dashboard,api}:automation:knowledge`, `…:write`, `…:memory`, `…:share`.
- Test kit: `MishkaAutomation.Test.Knowledge` (`memory!/2`, `note!/2`, `reader/2`), generators
  `knowledge_memory/1`, `knowledge_note/1`; the guide's "Knowledge's rows".
- Sites set up and projects made before this have no memories yet: TODO.md, #233.

## Gotchas

- GitHub Actions did not start (billing), so nothing here has been seen on CI (`FRICTION.md`).
- A lane runs its tests in its own worktree with `MIX_TEST_PARTITION`; the gitignored schema is
  made fresh with `mix ash.codegen setup` there.
- Postgrex has no `tsquery` or `halfvec` type: pass text to `to_tsquery`, a vector as
  `?::vector::halfvec(N)`.
- A partial identity used by an upsert needs `identity_wheres_to_sql` in the `postgres` block.
- A FilterCheck can be built from smaller expressions with `^`: `expr(exists(memory, ^rule))`.
- `MishkaAutomation.CrossSiteTest` reads every resource of the domain: a new one needs rows in
  `world!/0` and each write naming another row in `references/0` or `@engine_only`.
