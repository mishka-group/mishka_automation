<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Prompt versions: from a lesson to the live prompt (#339, #342)

A prompt version is a version of a workflow in which a step asks its model something else. A lesson becomes a line of
the draft, the examples, a shadow and then a share of the runs say how it does, and a person publishes it (ADR 0075,
0076, `docs/knowledge.md`).

## Where things are

- `learning/prompts.ex`: the prompts of a site, and the versions of one with their state, change, counts and shadow.
- `learning/rewrite.ex`, `learning/prompt_form.ex`: "Make it part of the prompt". `learning/wording.ex`: a model works
  the lesson in.
- `learning/shadow.ex`, `learning/shadow_form.ex`, `PromptShadow`, `PromptShadowAnswer`: in shadow.
- `learning/share.ex`, `learning/share_form.ex`, `VersionShare`: a share of the runs. `StartRun.shared/3` picks,
  `Publish.version/4` makes the same version live.
- `evals/sealed.ex`: held-back examples told as one count, and how many decisions they had a part in.
- `web/checks/versions.ex` (Prompt versions), `web/checks/loop.ex` with `learning/week.ex` (the eight steps),
  `web/evals/publish_check.ex` (the shadow's line before a publish).
- `test/scenarios/prompt_shadow_test.exs`: a lesson, its draft, the examples, the shadow, the publish.
- `test/scenarios/version_share_test.exs`: runs of both versions, each way back, the publish.

## Good to know

- Migrations: `decisions` on eval cases, the tables of the shadows and their answers, `candidate` on versions with the
  two columns on workflows and the table of the shares.
- The newest version is not always the live one: a version with `candidate` was never live. Whoever reads "the version
  before" leaves those out.
- A shadow finds the runs through the live step's check results, so a step with no check cannot run in shadow.
- The evals' limit of a month counts what shadows cost too (`evals/month.ex`, one read).
- The answers of a shadow are not kept, only what the checks said.
- An open page counts a share again after the minute's look, and only when a run ended or a card was answered
  (`VersionShare :moved`). The number of a draft is `Learning.Share.next/1` everywhere, never live + 1.
- A test that needs one look of a shadow calls `MishkaAutomation.Test.Evals.shadowed!/1`.
