<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The rules of the box (#24, #40)

"Workspace rules" on the page Coding agents: the box a new run starts in and the names it may reach.

## Where things are

- `lib/mishka_automation/coding/workspace.ex`: `hosts/1`, `allow/4`, `refuse/3`, `boxes/1`, `pick_box/3`.
- `lib/mishka_automation/resources/coding_host_change.ex`: one row a change, never written again. The list
  is what the rows of All sites and then the site's own leave standing, so each is a line of the activity log.
- `lib/mishka_automation_web/coding/workspace_card.ex` is the card with its window and its Undo.

## Good to know

- A name is exact: `hex.pm` does not open `repo.hex.pm`. An address, a port, a path and a name of the
  machine's own network are refused, and so is a second one of the same name.
- The list goes out signed with a round, so a round that runs keeps the one it started with.
- Who holds the settings area changes the rules. On All sites a master changes what every site starts from.
- An installed site needs `mix ash.codegen` and a migration: the table of the changes.
