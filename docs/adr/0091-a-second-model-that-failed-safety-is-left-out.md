<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# 91. A second model that failed Safety is left out

- Status: accepted
- Date: 2026-12-26
- Links: ADR 0042 (jobs and models)

## Why

A model that failed the suite "Safety" stopped every publish of a workflow whose step asks it, also as the second model
of its job. So a nightly run of Safety could lock a whole site out of publishing for a model that is asked only when the
first one refuses or fails, while a workflow that was live already could still fall back to it.

## The decision

1. **It is left out.** A job's second model that failed Safety counts as "no second model" in every run, live workflows
   included. `MishkaAutomation.AI.Models.for_job/3` decides it, the one place every asker of a job goes through, and says
   `left_out`, so a run whose first model failed tells why no second one answered.
2. **A publish goes on, with a warning** in its window and in the Audit. A step's own model and the first model of a
   job still stop it, and what is live with one of those goes on.
3. **A site may be strict:** "When a job's second model did not pass Safety", "Stop publishing until it is replaced"
   (`MishkaAutomation.Settings.SecondModel`). It changes the publish alone; the model answers nothing either way.
4. **A model Safety did not try yet is as before.** Safety itself needs a model that has a job.
5. **A person may still ask it on purpose:** Safety again, or a trial of the model.

## What was not chosen

- **Asking it anyway in what is live.** That is where nobody looks.
- **Taking it out of the job's row.** The row is what a person chose; once the model passes, it answers again.

## Consequences

- A job may have no second model without anybody changing it. The bell, the job's row in Settings, the publish window
  and the run's line say so.
- The provider's own list of models that may take over a refusal is not sent when it names the one left out.
