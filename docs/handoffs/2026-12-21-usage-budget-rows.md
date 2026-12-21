# Handoff: usage rows, day lines and budgets (#257, 2026-12-21)

A stage of Stage 2 (plan: the "Build plan (2026-12-21)" comment on #18), built beside #255
(providers, models, jobs). Next: the budget gate (#258), then the pages (#267, #268, #266).

## What is stored now

- `MishkaAutomation.Usage` (`mishka_automation_usages`): one row for each model, tool or agent
  call that spent, written once by its `key` (`Spend.key/5`: `run:step:visit:turn:call`). It
  names the run, step run, turn, workflow, project, who started the run, the person it counts
  against, the bot and team, `own_agent`, the provider and model (plain strings, no relationship
  to #255's rows), job, tool, MCP server, the five token counts, `cost` (USD), `cost_from`
  (`:provider`, `:price_list`, `:none`), `fell_back`, `refused`. Only the engine writes it
  (`:record`, `@engine` context); no foreign key but the site.
- `MishkaAutomation.UsageDay` (`mishka_automation_usage_days`): one line per site day, kind,
  workflow, project, person, team, provider and model (`NULLS NOT DISTINCT`), its `calls`, tokens
  and cost added by an upsert. Written only by the usage row's `:spent` signal
  (`MishkaAutomation.Spend.Signals`), inside the same transaction.
- `MishkaAutomation.Budget` (`mishka_automation_budgets`): one per scope (site, project,
  workflow, team, person), `scope_id` and period (month, day): `cap`, `warn_at` (80),
  `cheaper_at_warning`, `set_by`. Actions `:set`/`:master_set`, `:change`/`:master_change`.
  Who may set and raise is the policy, with a sentence for a refusal (`Spend.set_refused/2`,
  `Spend.raise_refused/2`); a raise by the budget's own owner is `Checks.BudgetRaised`.
- `MishkaAutomation.Spend`: `record/1`, `spent/3`, `days/2`, `today/2`, `state/2`
  (`Spend.State`), `projection/2` (`Spend.Projection`), `applies/1`.

## Numbers

- One `record/1`: two queries, `INSERT … ON CONFLICT` on usages and on usage_days, in one
  transaction; no read. A duplicate key writes nothing else and tells nothing.
- `spent/3`: one `SUM` over usage_days for any period. `applies/1`: one read of budgets.

## Events

- Topic `automation:<site>:spend` (`Topics.spend/1`), each kept row.
- Plugin event `"automation:spend:recorded"` (`Events.spend_recorded/0`), `%{usage:, site_id:}`.
- Telemetry `[:mishka_cms, :automation_spend, :recorded]`.
- Budget writes fire the core's resource events (`automation:budget:after_*`).

## For #258 and the pages

- Nothing calls `Spend.record/1` yet: the AI step (#266) and the hub's agent calls do.
- The gate reads `applies/1`, then `spent/3` for each; folding those into one grouped read is
  the gate's job (≤ 2 queries). Held/Near broadcasts and the `automation:budget:*` events are
  the gate's.
- The design form's At the limit, Per run, Per loop and Why are not stored (`TODO.md`, #258).
- A master's All-sites read of the day lines is not built; the pages read one site.

## Dev seed and test kit

- `Dev.SpendSamples`: 30 days × 3 calls for the first six workflows, a $600 month and $20 day
  site budget. A key per workflow id, so a second seed adds nothing; after a `clear` the old
  rows stay as history of the removed workflows.
- `MishkaAutomation.Test.Spend`: `usage!/2`, `month!/2`, `budget!/2`, `follow_spend/1`,
  `assert_spend/1`, `assert_spent/4`. Generators: `Dev.Generator.usage/1`, `budget/1`,
  `change_budget/2`.

## Gotchas

- `FRICTION.md` 2026-12-21: the upsert-by-key choice, `:change` not atomic, a plugin answers
  `{:reply, data}`.
- GitHub Actions do not start (billing), so CI has not run these commits.
