# Handoff: workflow states on AshStateMachine, sandbox run tags (2026-12-12)

Local `master` is 12 commits ahead of `origin/master` (from `42a73846` to `6ed2a124`), not pushed; the owner pushes.

## Done

- **Sandbox runs** show their real outcome pill plus a blue Sandbox tag everywhere a run is listed: Runs list, a workflow's Runs tab and Overview, the run page (once), the Control room trace and a step type's Runs tab. The Sandbox filter and count keep every sandbox run, failed ones too.
- **PostgreSQL 18+** is the rule (AGENTS.md, `docs/agents/ash.md`); CI pins `postgres:18`. Ash temporal resources are allowed, but a temporal read is one instant, so the Versions tab keeps its own `MishkaAutomation.Version` rows. Re-check at each Ash bump: #165.
- **Workflow states** move through AshStateMachine 0.3.1 (`state_machine` block in `resources/workflow.ex`). A refused move becomes a sentence in `MishkaAutomation.Workflow.States.message/1` ("It is archived, so it can't be archived. Bring it back first."). AshArchival was judged not a fit (`docs/agents/ash.md`, "Still to check"). Run and Wait states: #166.
- **Danger zone** hides Archive on an archived workflow; the archive question says "Its run is kept" for one run.
- Checked in Chrome as master and as the local-store site admin: publish, pause, resume, archive, restore, a refused archive; server log clean.

## Open

- #164 Runs list gap after a workflow delete; #165 temporal re-check; #166 Run/Wait on AshStateMachine.
- `mix.lock` in the working tree still carries the owner's own local changes; only the `ash_state_machine` line was committed.
