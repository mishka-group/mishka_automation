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

- Add `usage_rules` and the CI caller when the Mix project starts.

## Questions for the owner

- None.
