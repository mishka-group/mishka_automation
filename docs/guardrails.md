# Guardrails

How this project keeps written code honest. The full gate is `mix ci` (it runs in the test env);
CI runs the same steps as separate jobs through the shared Mishka workflow
(`.github/workflows/ci.yml`, see `.claude/skills/mishka-ci/`).

One-time per clone: `git config core.hooksPath .githooks`.

| Step | Tool | Catches |
|---|---|---|
| Dangerous git | `.claude/hooks/block-dangerous-git.sh` | push, hard reset, clean, forced branch delete by an agent |
| Permissions | `.claude/settings.json` | denied to an agent: force pushes, hard resets, cleans and stash drops, `mix hex.publish`, and an edit of a migration or a snapshot; asked first: `gh pr merge` |
| Push hook | `.githooks/pre-push` | says how far the branch is behind `master`, and that code changed with no test; it never stops a push |
| Commit hook | `.githooks/pre-commit`: `mix format --check-formatted` and `mix credo --strict` on staged files | style and smells before they are committed |
| Design | `node test.mjs smoke --app ../site/index.html` in `develop/mishka_automation_design/kit2` | a design control that does nothing or throws |
| Design rules | `node test.mjs static` there, after `python3 build.py` | the canvas template rules |
| Audit | `mix hex.audit`, `mix deps.audit`, `mix deps.unlock --check-unused` | retired or vulnerable packages, unused locks |
| Compile | `mix compile --warnings-as-errors` | every warning |
| Format | `mix format --check-formatted` | style drift |
| Spark DSL | `mix spark.formatter --check`, `mix spark.cheat_sheets --check` (only when the repo defines a DSL) | stale `locals_without_parens`, stale DSL cheat sheets |
| Lint | `mix credo --strict` (with `ex_slop` and `jump_credo_checks`, `.credo.exs`) | bugs, smells, patterns written by habit |
| Patterns | `mix mishka_automation.credence` (`test/support/mix/tasks/`) | code that works but is written the slow or roundabout way |
| Security | `mix sobelow --config` (`.sobelow-conf`) | unsafe code and config |
| Types | `mix dialyzer` (exceptions in `.dialyzer_ignore.exs`, each with its reason) | wrong shapes |
| Copies | `mix ex_dna --max-clones 0` | copied code |
| Tests | `mix test --warnings-as-errors` | behaviour |
| Licenses | `reuse lint` (`REUSE.toml`; the REUSE workflow runs it by hand from Actions) | a file with no SPDX header or entry |

**What the first two rows do not hold.** Both match the text of a command, not what it does: a script, an
alias or `git -C <dir> push --force` passes, and an `Edit`
rule does not see a program that writes the file itself. They stop a slip. What must hold whoever runs
it needs branch protection on GitHub. A command that is refused goes to the owner, never to another
spelling. The settings count only in a session started at the root of this repo.

## Project checks

Rules no general tool knows become tests here. A `FRICTION.md` row seen twice becomes one.

| Check | Test | What it catches |
|---|---|---|
| One site never sees another | `test/mishka_automation/cross_site_test.exs` | For every tenant resource of the domain (read from `Ash.Domain.Info.resources/1`): a read, a count or a get from another site, or an empty site, that answers a row of this site; a create, update or action that names another site's project, workflow, run, card, connection, person or other id; an engine-only write a site admin or a master may call; a master read that sees less than the site's own. A new resource, or a new action that takes an id, fails it until it is covered. |
| Card notices reach the right people | `test/mishka_automation/decisions/card_notices_test.exs` | A new card, its reminder or a given card whose bell notice misses one of the people it asks (by name, role or permission), reaches someone it does not ask or someone of another site, ignores a site's or a person's notice setting being off, or reminds a person twice in the time of "Remind after" because two cards wait. |
| Every plugin point is probed | `test/mishka_automation/plugin_points_test.exs` | An event of `MishkaAutomation.Events` with no probe test that installs a hook and sees Automation use its answer, a probe file that no longer installs its hook, or an event with no row in `docs/testing-plugins.md`. |
| The agent files hold | `test/mishka_automation/agent_files_test.exs` | `AGENTS.md` over its size, a hard rule's number gone, a pointer to a file that is not there, a page of `docs/agents/` nobody points at, a private extension named in the agent files, a deny rule taken out, and the git hook: what it lets through and what it refuses. |
| No test counts renders to wait | `test/mishka_automation/counted_renders_test.exs` | The same page rendered (`render/1`, `render_async/2`) twice or more with nothing between, or a `for _ <- 1..3` that only renders, anywhere in `test/` or in the test kit that ships in `lib/mishka_automation/test/`: it passes on a quiet machine and fails on a busy one. Wait for the event with `assert_receive` and a pattern, or call `settled/1` (`MishkaAutomation.Test.Case`). It has no list of exceptions. |
