<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# "Ask the assistant to fix it" on the card of a changed answer (#358, ADR 0079)

- `Builder.AnswerFix`: `offer/2` and `ask/2` for the card, `of/1` and `replay/2` for the answer.
  `Builder.AnswerFix.Reads.only?/3` says whether a change is only reading.
- The press is a `:panel` part of the Decisions page (`Decisions.AnswerFixPanel`), so the card's own buttons
  know nothing of it.
- The mark is in the message's `about`: `"fixes"` names the run that asked, `"apart"` on the answer holds what
  was refused. No column was added.
- A new step type that only reads is not known to `Reads` (its `@own` names Change the data and the Lua
  script): a change of it is listed apart, which is safe and one press more.
- The builder's page opens on the Assistant tab when a message waits, also for a workflow that ran.

Tests: `builder/answer_fix/reads_test.exs`, `scenarios/fix_changed_answer_test.exs` (a site admin and a master).
