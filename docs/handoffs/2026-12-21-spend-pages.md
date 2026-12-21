# Handoff: spend on People, one person, the Overview and the Control room (#268, 2026-12-21)

A stage of Stage 2 (plan: the "Build plan (2026-12-21)" comment on #18), built on #257's rows.
Next: the budget gate (#258), the Budgets page (#267), the AI step and its costs (#266).

## What the pages read now

- `MishkaAutomation.Spend.Page`: every number below, read from `UsageDay` (never a sum over
  `Usage`, except the last two minutes) and `Budget`. `site_id` nil is a master on All sites
  (the new `:every_site` reads of `Usage`, `UsageDay` and `Budget`, skipped as hub tools);
  `reads?/1` is the role gate (`Usage.readers/0`); `reader/3` is the site gate: `site_id` nil or
  another site only for a master (`Helper.master_user?`), refused before any query otherwise.
  Money is `money/2` ("$412.60") and `dollars/1` ("$412").
- **People**: the Spend column ("$12.40 of $40", "$0.00 · no limit set", "—" for a reader who
  may not read usage). Two aggregates in the roster's one people read (`:spent`, `:cap`), so the
  table costs no extra query.
- **One person**: the Spend tile, Usage this month (spent, of the cap, the limit sentence, runs
  started, steps on their own agent, cards answered, 14 days with the first day's date). One
  more query (the 14 days); `:own_steps` is a uniq count of `step_run_id` over `Usage` with
  `own_agent`, only on this page.
- **Overview**: the band's Spend this month and Fuel for the month (spent, cap, the bar with the
  95% marker only under a cap, start, today's day, projection, Models, Tools and Coding agents,
  "No calls yet" for a part with no calls). Two queries (`month/3`).
- **Control room**: model calls a minute with tokens and the 12 ten-second spans, spend of the
  month with its line, the map's Budgets box, a trace's Tokens and Cost. Three queries for the
  page, one for a trace (`run/3`).
- **The log's Models chip** counts every line whose kind starts with `model_`
  (`Run.Log.source_of/1` and the `source` calculation agree; `run_log_test.exs`).

## Live

`Usage` now publishes on `automation:spend` too (`Topics.spend(nil)`), so a master on All sites
hears every site. The four pages follow `Topics.spend/1`. The Overview's read telemetry carries
`:spent` (dollars, a float) for tests to wait on.

## Host

`Usage` has two new indexes (`[:site_id, :inserted_at]`, and `[:site_id, :person_id, :day]` where
`own_agent`): the host runs `mix ash.codegen` and `mix ash.migrate`.

## Dev seed and tests

- `Dev.SpendSamples` also sets a $40 month budget for each seeded workflow's owner who is a
  person of the site (a master is no site's person, so `BudgetScope` refuses them).
- `test/mishka_automation/spend/page_test.exs` (reads and their query counts),
  `test/mishka_automation_web/spend_pages_test.exs` (the four pages, site admin, master on All
  sites and on a picked site, another site's rows, a reader without the run area, live).

## Left for other stages

- Runs' and Workflows' cost columns, One run's Cost tab: #266 (its body names them).
- Change the budget on one person: hidden until the form of #267.
- The Settings provider cards' and jobs' calls and spend: still the Settings samples
  (`TODO.md`, Settings).
- The AI step writes its log lines with a `model_` kind (for example `model_call`) so the Models
  chip counts them (#259, #266).

## Gotchas

- `people/scale_test.exs`: "25 People rows" ran 106 ms against its 100 ms bar here, and 110 ms
  with the two spend aggregates taken out, so the bar is this machine's load, not the change.
- The Overview and Control query bars rose by two and three (`overview_page_test.exs` 17,
  `control_page_test.exs` 20): one grouped read per tile group, the same for six workflows or
  a thousand.
