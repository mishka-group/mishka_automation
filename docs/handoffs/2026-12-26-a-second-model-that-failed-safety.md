<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# A job's second model that failed Safety is left out

Why: ADR 0091.

| Part | Where |
| --- | --- |
| The one place that leaves it out, `left_out` in its answer | `AI.Models.for_job/3` |
| The line "No second model answered: ..." of a call that ended | `AI.Call`, `AI.Models.left_out/1` |
| What holds a publish and what only warns | `Evals.Safety.held/2`, `Evals.Safety.left_out/2` |
| The site's switch | `Settings.SecondModel`, field `second` of `Settings.JobsForm` |
| The box in both publish windows, the Audit's `model_left_out` | `Evals.PublishCheck`, `AI.StepAudit` |
| The job's row in Settings | `FieldTypes.JobRows` |

Who asks a job's models, and what each does with one left out:

| Caller | Then |
| --- | --- |
| Steps, agents, bots, the assistant, the writer and the judge of evals (`AI.Call`) | the call ends with the first model's reason and the line |
| The budget gate | nothing to fall back to: it does what it does for a job with no second model |
| The night on second models (`AI.Evals.Tried`) | nothing to try; a person may name the model on purpose |
| The most a trial may cost (`AI.Evals.Worst`), the judge's bench (`AI.Judge.Bench`) | counted without it |
| "No model answers this step" (`AI.Unanswered`) | it does not count as one that answers |

## Gotchas

- A step's own model and a job's first model are as before: they stop a publish, and what is live goes on with them.
- A provider's own list of models that may take over a refusal is not sent when it names the one left out.
- The Audit reads Safety for every draft with an AI step: one query, however many steps.
