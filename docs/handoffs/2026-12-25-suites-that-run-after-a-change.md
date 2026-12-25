<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Suites run after a tool or a plugin changed (#43, #335)

| Part | Where |
| --- | --- |
| Which suites a changed tool or package starts | `MishkaAutomation.Evals.AfterChange` |
| The tools a suite's cases use | `c:MishkaAutomation.Evals.Subject.tools/1` |
| A suite of one tool or skill, of one step's prompt | `MishkaAutomation.AI.Evals.Tool`, `MishkaAutomation.AI.Evals.Prompt` |
| "Which one?" in New suite | `c:MishkaAutomation.Evals.Subject.things/2`, the suite's `tests` |
| What an agent read, kept and told again | `MishkaAutomation.Evals.Trial.reads/2`, `read_key/2` |
| `mix automation.eval` | `MishkaAutomation.Evals.Terminal` |

## Gotchas

- An agent's kept reads go by the tool and what it was asked. The model is not part of their mark, so another
  model tried on the case is told the same; a call nobody made before is read for real.
- A run asked because a tool or a plugin changed reads again: it starts without what the cases kept.
- A prompt's suite holds a `workflow_id` and is still `kind: :made`. Ask the kind, never whether the id is nil.
- A prompt's case names what the step read by a flat name (`fetch_body` for `steps.fetch.output.body`). A new
  version of the prompt that reads something else shows that field empty in the case form.
- A run keeps the versions of the packages its work is made of (`AfterChange.packages/1`). They are compared when a
  node starts, so a suite that never ran is not asked.
