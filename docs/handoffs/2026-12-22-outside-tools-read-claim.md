<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# An outside tool is a change until a person confirms it reads (#186), and a team's budget (#58)

Why and what it costs: ADR 0046.

## Where things are

- `hub/servers/read_claim.ex`: what the server says, whether the confirmation holds, what changed
  since, the risk that follows, and the mark (a hash of each part) a confirmation stands on.
- `hub/servers.ex` `hub_tools/1`: the one place an outside tool is built, so every door follows. A
  server read with a select holds the fields its doc names, `kind` and `url` among them.
- `settings/stand_ins.ex` `tool_reads/1`: the site's confirmations, `automation.tools.reads`, from
  the settings' memory. Written only by `ToolChange :record` (`:reads_confirmed` needs a why,
  `:reads_withdrawn`), with its line of the activity log.
- The pages: a tool's Policy tab (`tool-claim`) and a server's Tools tab
  (`hub-server-tool-confirm`); both go through `Library.ToolChanges.reads/5`.
- `HubServerHealth`: the minute's check reads a server's list again once it is an hour old.
- Tests: `OutsideServer.confirm!/3` confirms as a person does. `hub/read_claim_test.exs` runs every
  door before and after; `hub_outside_page_test.exs` has the pages.
- `resources/__validations/budget_scope.ex`: the `team` scope is refused with a sentence and the
  form does not offer it.

## Open

- After the host takes this, each outside tool that only reads is confirmed once by a person.
- A server where each person signs in: its list is read again only by a person's Refresh.
- #58: when teams have rows, `BudgetScope` reads theirs, `BudgetForm.scope_options/0` offers the
  card again, and `budget_test.exs` makes its team's budget through the action.
- A look in Chrome as a master and as a site admin.
