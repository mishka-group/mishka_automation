# Handoff: checks on live runs, packs and findings (#336, #337, 2026-12-24)

Stages 9 and 10 of the plan on #25. Decisions: ADR 0066 (a step goes on when its checks pass) and ADR 0069
(known findings). For a plugin's author: `docs/evals-plugins.md`, "On a live step" and "A pack of checks".

## What is built

- **The engine**: `Engine.StepChecks` reads a step's output right after it is made; `Evals.Grading` asks the
  checks beside each other; every verdict is a `StepCheck`.
- **Packs**: `Evals.Pack` (plugin kind `:check_packs`; the core's `content` and `cms`), `CheckPack` (what a site
  made, added or switched off), `Evals.Packs` reads both and opens a step's line (`expand/2`).
  `Evals.Profile` is how much of its packs a step uses.
- **Findings**: `Evals.Findings.note/4` before the step is held, `release/2` once the last new one is known,
  `counts/2` for a page. `Finding :know`, `:block_again`, `:ask_known`; a security check needs a second person
  (`Changes.AskKnown`, `Hooks.FindingAnswered`).
- **Which record a step's output holds**: the optional `records_of/2` of a step type; "Use a CMS tool" has it.
- **Gates**: `Evals.PackGates.last/2` (24 of each pack, one query) and `week/3` of one check.
- **The builder**: the Checks of a step (`Builder.StepChecks`), with packs, profile and checks of its own.

## For who comes next

- A judge may be a check of a step and may ask or note, never hold (#333 measures how often it is right).
- A check that runs a program is a plugin's grader with `kind: :verifier`; no form takes a command.
- A finding is told apart by `Evals.Findings.mark/3`: change what it hashes and every known one is new.

## A host that updates

One `mix ash.codegen` and `mix ash.migrate`: `mishka_automation_step_checks`, `mishka_automation_check_packs` and
`mishka_automation_findings`.
