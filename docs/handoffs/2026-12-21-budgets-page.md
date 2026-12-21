# Handoff: Budgets on Trust and budgets (#267, 2026-12-21)

A stage of Stage 2 (plan: the "Build plan (2026-12-21)" comment on #18), after the usage rows
(#257), the budget gate (#258) and the spend pages (#268). What #258 left (the form's At the
limit, Per run, Per loop and Why, the Settings switch, the held alert) is #272.

## What the page shows now

The Autonomy levels page (`Trust.Index`, title kept since #168) has a Budgets part between
Requests and History, with its jump tab (`?tab=budgets`) and **New budget** in the head. It is
drawn only for a reader of the spend (`Spend.Page.reads?/1`).

- **This month** (`?view` absent): the site's spend (ticks when it moves), "of $cap" or "no
  limit set", "On track for $x by <last day>" (rose when the pace passes the cap), **Change the
  site budget** (the site month budget's form, or a new one with the scope Site), one bar a day
  against the daily limit (the site day budget; a day over it rose, today purple and blinking,
  days to come grey). Then the chips All, Workflows, Teams, Projects, People (`?show=`) and the
  budget rows: a gervaz table on `Budget :rows` (`Templates.TrustBudgetRows`), twenty a page,
  each with its tile, name, bar with the warning mark, "$spent / $cap" and On track, Near limit
  or Held (`Spend.State`), the row opens its form, the arrow its page. Empty: "No budget of this
  kind". A master on All sites reads every site together, with a line that says budgets are set
  for each site, and no Change.
- **Today** (`?view=today`): today so far of the daily limit, its share with the hours to go, a
  bar an hour, "Where it went today" (the four workflows that spent most, each with its runs,
  then Everything else), and the day's end in the site's zone.
- **By model** (`?view=model`): one share bar, a row for each model (up to eight, then Other
  models), Tools that cost money and Coding agents; a row opens a drawer with its projects.
- **New budget / Budget of <name>** (`Trust.BudgetForm`, gervaz form `:trust_budget`, window
  `Trust.Budgets.Form`): scope cards (site, project, workflows, person; teams wait for #58), the
  pickers, amount 1 to 5000 USD, Day or Month, the warning line, the cheaper model. Toasts as the
  board words them (set, there was one already, the site budget, changed, hold lifted). A
  refusal is the policy's sentence (`Spend.set_refused/2`, `raise_refused/2`).
- **Other pages open the same form** through the address (`Budgets.Form.path/1`):
  `?budget=new&workflows=<ids>` from Workflows' selection bar (at most 50), the workflow's Trust
  tab (**Change the budget**), a person's Usage this month (**Change**, `?budget=new&person=`),
  and `?budget=<id>` for one budget. The address is cleared once the form opens.

## Reads and queries

| Read | Queries |
|---|---|
| This month (`Spend.Budgets.month/3`) | 2: the month's day lines (total and each day) and the site's two caps |
| Today (`today/3`) | 3: today's usage rows by hour with the runs, the caps, the top workflows |
| By model (`models/3`) | 2: the month's models, then their sums with tools and agents |
| A model's drawer (`model/4`) | 3: its projects, their sums, their names |
| The budget rows (`Budget :rows`) | 1 a page: what each spent is a SQL calculation on the day lines |

Every number is a sum of `UsageDay`, the same as `Spend.spent/3` (the tests compare them), except
today's hours and runs, read from `Usage` (index `site_id, inserted_at`).

## Live

The page follows `automation:<site>:spend`. A burst of calls reads the shown view again at most
once every 2 s (`spend_soon/1`) and draws again only the budget rows the calls counted against
(one read of their ids, then `Table.Web.Live.touch/2`). Budget writes reach the rows through
gervaz realtime (`automation:budget:<site>:changed`, `Budget` now publishes), and the month's
caps are read again.

## Still sample or missing

- The By model price-list note with Try again: nothing refreshes prices (TODO.md, #73).
- At the limit, Per run, Per loop, Why: #272. Teams: #58.

## Tests

`test/mishka_automation/spend/budgets_test.exs` (the reads, their query counts, equal to Spend),
`test/mishka_automation_web/trust_budgets_test.exs` (the page: master, site admin, another site's
budget, the form's checks, who may raise, live), `workflows_page_test.exs` (the selection bar).
