<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# One answer on a tool's page (#182), and requests counted by the database (#168)

## Where things are

- `hub/rules.ex` `here/3`: what really happens with a tool on a site under the tightest rule, for an
  agent, for a workflow's step and at each of the four levels. The tool page's head, its Used by
  rows, the table of levels and the result over the rules read it; the three policy cards keep the
  site's own choice.
- `resources/__calculations/request_standing.ex`: `ready`, `checks` or `runs` of a level's request,
  in SQL, under each site's rule (`Trust.Checklist.rules/1`). It says the same as the panel's
  checklist (`Trust.Checklist`): change both together; `trust/page_test.exs` compares them.
  The counts are one aggregate and a group's page reads its own rows only.
- `Tools` `:down`: an outside tool whose server does not answer. The tool page draws the band and
  "Server unreachable"; a call that came while the page is open is marked (`mk-new`).
- `decisions/card.ex`: a card of an MCP hub call (`"card_class" => "hub"`) has no run, so its words
  name the call (`{"call", nil, nil}` of `on_reject/1` and `on_expire/1`).
- `hub_coding_later`: what "Coding agents" and "Use your agent inside a workflow" on the hub say.
- The Library board (`kit2/pages/Library.page`) has the "N more" tile and "N more categories". The
  kit's scripts look for the logo in a `mishka_cms` checkout beside the repo.

## Open

- A look in Chrome, as a master and as a site admin: the tool page under a rule of each kind, a
  person's page and the hub's servers at 1024 px, a request's panel with a long workflow name.
- The engine's level gate of a "Use a CMS tool" step reads the step's own effect; an AI step's
  reads the tool's. The table of levels says that difference in words.
- An unknown MCP address still reads one row (TODO.md, #188).
