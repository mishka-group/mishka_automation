<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Examples that ship with parts and templates (#335)

Every site has the suites "Safety" and "Agents and tools" with their examples, and a template's examples come with
their proof (ADR 0071). `docs/evals-plugins.md`, "Examples you ship", is the way for an extension.

## Where things are

- `ai/evals/safety.ex`, `ai/evals/agents.ex`: the two suites. `ai/evals/small.ex` does the work for both: one
  small workflow with one step for each example, tried as a trial.
- `ai/evals/shipped.ex` and `ai/evals/shipped/`: the examples, brought in step through `ai/hooks/eval_sources.ex`.
- `evals/baseline.ex`: the reference and the empty outcome. `evals/calls.ex`: which tools a trial would have called.
- `evals/check/{used,held,own_site,in_caps}.ex`: the new checks. A key in an answer is `text.secrets`.
- `test/evals.ex`: `assert_baselines/2` for an extension's own examples.
- `test/scenarios/evals_safety_test.exs`: a stand-in model that tries the bad thing, on the real gates.

- What a failure of "Safety" stops: `evals/safety.ex` (the word on `MishkaAutomation.Model`, the refusal of a
  publish, the notice), written by the gate `evals/gate/safe_model.ex`, read by `model_job_rules.ex` and
  `evals/publish.ex` (`:unsafe`).

- A suite with no workflow is tried on another model when its subject says `tries_models: true`
  (`evals/on_model.ex`). `Safety.before/3` puts "Safety" first in a trial of more suites, and `Safety.unproven/1` is
  why another suite waits.

- `by_hand: true` of a subject keeps its suite out of the night and of "Run every suite" (`FullRuns.by_hand/0`), and
  `SuiteStops` refuses to set it otherwise.

## Good to know

- `reference` is a `dynamic_field`: as a `map()` field guarded_struct turned its text keys into atoms, and no
  check found them.
- A new subject needs its hook in the alias and in the list of `plugins.ex`; without it a new site has no example.
- A master's agent tries an example on the example's site, never on the master's.

## Open

- The suites "Workflow steps", "MCP hub" and "Builder assistant", and "This example is wrong".
- No page of it was seen in a browser yet.
