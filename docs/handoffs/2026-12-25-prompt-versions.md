<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Prompt versions: from a lesson to the live prompt (#339)

A prompt version is a version of a workflow in which a step asks its model something else. A lesson becomes a line of
the draft, the examples and then a shadow say how it does, and a person publishes it (ADR 0072, `docs/knowledge.md`).

## Where things are

- `learning/prompts.ex`: the prompts of a site, and the versions of one with their state, change, counts and shadow.
- `learning/rewrite.ex`, `learning/prompt_form.ex`: "Make it part of the prompt". `learning/wording.ex`: a model works
  the lesson in.
- `learning/shadow.ex`, `learning/shadow_form.ex`, `PromptShadow`, `PromptShadowAnswer`: in shadow.
- `evals/sealed.ex`: held-back examples told as one count, and how many decisions they had a part in.
- `web/checks/versions.ex` (Prompt versions), `web/checks/loop.ex` with `learning/week.ex` (the eight steps),
  `web/evals/publish_check.ex` (the shadow's line before a publish).
- `test/scenarios/prompt_shadow_test.exs`: a lesson, its draft, the examples, the shadow, the publish.

## Good to know

- Migrations: `decisions` on eval cases, the tables of the shadows and their answers.
- A shadow finds the runs through the live step's check results, so a step with no check cannot run in shadow.
- The evals' limit of a month counts what shadows cost too (`evals/month.ex`, two reads).
- The answers of a shadow are not kept, only what the checks said.
- A test that needs one look of a shadow calls `MishkaAutomation.Test.Evals.shadowed!/1`.
- The dot "5%" is passed over for every version until a share of the runs is built (#342).
