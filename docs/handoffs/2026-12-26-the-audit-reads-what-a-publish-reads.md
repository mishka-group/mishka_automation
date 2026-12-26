<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The Audit reads what a publish reads, and two finds in Evals

| Part | Where |
| --- | --- |
| Every step a model that failed Safety holds; a step that names no job asks the default one | `Evals.Safety.held/2`, `refusal/2` is its first |
| The to-do item "Its models passed Safety", listed only when it holds | `AI.Hooks.ToDo` |
| Step types that are off, for the refusal and the Audit | `Changes.StepTypesOn.off/2` |
| What the examples say of the draft | `Evals.Publish.by_examples/3` |
| An email that nobody it names could get, refused at the publish | `SendEmail.Recipients.nobody/3`, `Changes.Publish` |
| "From 0.1 to 50 US dollars." before a person types | `Spend.Words.range/2` |
| The words of what a failure stops wrap in their column | `Evals.Parts.gate/1` |

`test/mishka_automation_web/builder/holds_test.exs` walks every kind of hold: the publish is refused, and the Audit
holds it under its rule. A new hold gets its case there.

## Gotchas

- An email whose reader is known only when it runs (from the start's data or an earlier step) holds nothing.
- The hold is asked at a publish alone. What is live goes on when nobody can be reached any more.
- Budgets hold no publish; they stop a run.
- An extension that refuses in `builder:publish:before` is not known beforehand. It adds a to-do item or an audit check.
