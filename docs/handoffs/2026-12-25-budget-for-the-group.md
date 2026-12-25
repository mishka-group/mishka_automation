<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Budget for the group (#33)

What the steps of a group may cost in one run, in US dollars, set on its Group tab and held before each call that
costs, where the other caps are asked (`docs/ai.md`, "The budget gate").

## Where things are

- `workflow/draft.ex`: a group's `budget`; `group_budgets/2` writes on each step the budgets of the groups around it,
  the nearest first. `Draft.of/1` takes them off again.
- `spend/group_cap.ex`: the lock of the run, what was spent and is in flight, whether a call fits, the sentence.
- `ai/hooks/budget_gate.ex`: the decision `:per_group`, after a budget's `per_run` and before its period.
- `groups` on `Usage`, `SpendHold` and `CodingTask`: the keys of the groups a call counts against.
- The way to a call: `Engine.Piece`, `Engine.Chunks`, `Engine.StepChecks` (a judge's reading), `Memory.Run`,
  `Knowledge.RunReaders`, `StepType.Script`, all as `group_budgets` of the context.
- `builder/group_setup.ex`, `builder/typed.ex`, `web/builder/document.ex` (an agent never raises or clears one).
- `web/run/page.ex` `held_by/2`: a run that failed on it names the group and links its tab.
- Tests: `spend/group_budget_test`, `ai/budget_gate_nodes_test` (on real connections), `knowledge/spend_test`
  (durable and in memory), `builder/outline_keys_test` (Alt+Up and Alt+Down).

## Good to know

- `limits.max_cost` of a workflow is held the same way: `GroupCap.run/1`, under the key `*`, last on each step. It is
  set in the workflow's code or by an agent, which never raises it. No form shows it.
- `Knowledge.Helpers.apart/1` calls an embedder and a reranker beside a memory run, whose memory is limited.
- Migrations: the column `groups` on the tables of the usages, the holds and the coding tasks.
- It is a limit of the run, so it says "Stopped" and nobody is asked to let it go on, as for `per_run` and an
  agent's most cost (ADR 0045). "If a step fails" of the group decides what is next.
- A version published before keeps no budget until it is published again.
- A workflow the group calls is a run of its own, and a trial of an eval suite counts against no budget of the
  workflow: the same as for `per_run`.
- A coding agent's cost is counted when it is told, and no budget is asked before it starts, a group's neither.
- In a memory run the group's calls name an id of the run made for that (`spends_as`), since the run has no row and
  its key may be any text.
