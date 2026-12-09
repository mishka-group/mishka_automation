# Guardrails

How this project keeps written code honest. The full gate is `mix ci` (it runs in the test env);
CI runs the same steps as separate jobs through the shared Mishka workflow
(`.github/workflows/ci.yml`, see `.claude/skills/mishka-ci/`).

One-time per clone: `git config core.hooksPath .githooks`.

| Step | Tool | Catches |
|---|---|---|
| Dangerous git | `.claude/hooks/block-dangerous-git.sh` | push, hard reset, clean, forced branch delete by an agent |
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

## Project checks

Rules no general tool knows become tests here. A `FRICTION.md` row seen twice becomes one.

| Check | Test | What it catches |
|---|---|---|
| One site never sees another | `test/mishka_automation/cross_site_test.exs` | For every tenant resource of the domain (read from `Ash.Domain.Info.resources/1`): a read, a count or a get from another site, or an empty site, that answers a row of this site; a create, update or action that names another site's project, workflow, run, card, connection, person or other id; an engine-only write a site admin or a master may call; a master read that sees less than the site's own. A new resource, or a new action that takes an id, fails it until it is covered. |
| Card notices reach the right people | `test/mishka_automation/decisions/card_notices_test.exs` | A new card, its reminder or a given card whose bell notice misses one of the people it asks (by name, role or permission), reaches someone it does not ask or someone of another site, or ignores a site's or a person's notice setting being off. |
| Every plugin point is probed | `test/mishka_automation/plugin_points_test.exs` | An event of `MishkaAutomation.Events` with no probe test that installs a hook and sees Automation use its answer, a probe file that no longer installs its hook, or an event with no row in `docs/testing-plugins.md`. |
