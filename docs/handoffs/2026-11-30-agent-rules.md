# 2026-11-30: agent rules for Mishka Automation

## Done

- `AGENTS.md` (the single source of agent rules, adapted from the Mishka CMS host), with `CLAUDE.md`,
  `GEMINI.md`, `.cursorrules` and `.github/copilot-instructions.md` pointing to it.
- `GLOSSARY.md` with the words settled in issue #2; `FRICTION.md`; `docs/adr/0001` (our own engine).
- `docs/INDEX.md`, `docs/contracts.md` (as the host's), `docs/guardrails.md`, `docs/agents/`.
- `.claude/skills/` from the host: Mishka code design, CI, release, and Matt Pocock's skills (MIT,
  listed in `REUSE.toml`, text in `LICENSES/MIT.txt`).
- `.claude/settings.json` turns on the review plugins and the dangerous-git hook.
- `.githooks/pre-commit` from the host.

## Checks

- No code yet; nothing to run but the design's own tests, which this change does not touch.

## Guessed

- `FRICTION.md` row 2026-11-30: the triage labels were missing on the tracker; now created.

## Next

At the first code stage, with the Mix project (owner, 2026-11-30), add what the Mishka CMS host has
and this repo does not yet:

- [ ] The Mix project from Igniter (`mix igniter.new`, dependencies with `mix igniter.install`), then `.formatter.exs`, `.credo.exs`,
  `.sobelow-conf`, `.dialyzer_ignore.exs`, `.tool-versions`.
- [ ] `usage_rules` (dev only, newest) and `mix usage_rules.sync --yes`; commit the links in `AGENTS.md`.
- [ ] The shared CI callers in `.github/workflows/` and `.github/CI.md` (`mishka-ci` skill).
- [ ] `test/mishka_automation/agent_files_test.exs`: the pointers to `AGENTS.md`, links that exist,
  and every `FRICTION.md` row saying what catches it.
- [ ] A `mix automation.state <resource> <id> [--site <site_id>]` task: a record as text, like
  `mix cms.state`.
- [ ] `LICENSE` and `LICENSES/Apache-2.0.txt` with an Apache-2.0 entry in `REUSE.toml`; `README.md`
  and `CHANGELOG.md` at the root.
- [ ] Project check tests as the host's (`test/mishka_cms/`), each when its first rule appears.

## Questions for the owner

- None.
