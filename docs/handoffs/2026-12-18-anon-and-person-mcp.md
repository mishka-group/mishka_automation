# Handoff: MCPs anyone can call, made by a site admin, and MCP access on the person page (2026-12-18)

Branch `laneb/anon-person-mcp` in the worktree `_auto_lane_b`, on `fix/hub-key-window`. Not
pushed: the coordinator cherry-picks. Built from the owner's items 4 and 5 and Fable's plan
(`_owner_answers/plan-4-5-anon-and-person-mcp.md`, outside the repo). The plan's sub-issues of
#188 were not filed: this lane may not post.

## Done: item 4, "Anyone, with no sign-in"

- **The wall holds more.** `Hub.Tool.open_problem/1` also drops a tool on a resource with no
  `Ash.Policy.Authorizer` (`:no_policies`) and a read whose policies certainly refuse a caller
  with no user (`:refuses_nobody`, `Hub.Reach.refused?/2`).
- **Forged rows prove it.** `test/mishka_automation_web/hub_open_forged_test.exs`: a forged form,
  a forged action, a row written past every validation (`HubOpenCase.forge_open!/2`), a closed
  site, and a declaration or policy changed after the pick. A stranger never reaches a tool that
  needs a sign-in, and no Ash action of one runs.
- **One offer.** `Hub.Open.offer/1` is what the New MCP picker lists (and says why it holds) and
  what `Validations.HubMcpOpen` takes.
- **Every site may, unless a master closed it** (ADR 0032, amends ADR 0024 point 1):
  `automation.hub.closed_sites`, `Open.closed?/1`, `Open.allowed?/1`, `ToolChange :closed_sites`
  (`MishkaAutomation.close_hub_sites/3`). Closing needs no why, opening again does. The door, the
  card, the save, the pill, Settings and `HubCall :flush_open` (now over `SiteState.stream/0`)
  read it.
- **Masters are told** in the bell (`automation:hub:open_made`, a NoticeSettings switch) from
  `Changes.HubMcpOpened`.
- **`"hub:open_gate"`** (`Events.hub_open_gate/0`) lets a plugin refuse a save with its own
  sentence; asked last by `HubMcpOpen`, never by the door.
- **A refused open call counts two** against its address (`OpenLimits.refused/2`), and every
  request to an open MCP is counted by address before a closed site refuses it.
- **"No longer open to anyone"** on an open MCP's Tools tab for a pick the offer no longer holds
  (`McpPage` `open?`).

## Done: item 5, MCP access from the person page (ADR 0033)

- **One rule, three shapes.** `Hub.Auth.refusal/3`, `mcps_for/3` (a filter on `HubMcp`) and
  `groups_for/2` (the built-in MCPs); `test/mishka_automation/hub/person_mcps_test.exs` proves
  they agree for every kind of person and MCP.
- **A person is listed only on an MCP of listed people** (`HubMcpPersonOnSite`).
- **"MCPs they may use"** is the first section of the Agent access tab
  (`Hub.PersonAccess`, a LiveComponent that holds its own windows, `People.Show`): built-in
  chips, then `HubMcp`'s table in its `:person` view (`:hub_list`/`:master_hub_list` with a
  `person` argument, `Preparations.HubMcpForPerson`, `Calculations.HubMcpPersonOn`,
  `Hub.Numbers.person_on/3`), drawn by `Templates.PersonMcpRows`. Live both ways: the MCP table
  follows `HubMcpPerson` and `HubClient` (`also`).
- **Add to an MCP**, **New key** (`KeyWindow.for_person/2`), **New MCP for them**
  (`McpWindow.for_person/1`), **Take off** with Undo (`Actions.person_off/3`, `person_back/2`,
  shared with One MCP's People tab). A fixed value is read only and filled from the page.
- **`"hub:person_actions"`** (`Events.hub_person_actions/0`) hides or adds a button; on a phone
  they fold into "Manage access".
- A site user who is only on an MCP's list is a person of People (`People.Roster`), and the MCP
  page's people link to their tab.

## Checks

- Targeted tests of each commit; then the hub, people, person and settings suites with the
  events test: 1067 pass (5 properties). `test/mishka_automation_web/person_mcps_page_test.exs`
  has 21.
- `mix compile --warnings-as-errors` in dev and test, `mix format --check-formatted`,
  `mix credo --strict` on the 60 touched files: clean.
- In Chrome as a master, on a copy of the host that runs this branch: a site user's and a staff
  person's "MCPs they may use", Add to an MCP (search, none left), New MCP for them (access
  locked, the row slides in), Take off with its question and Undo, a row's New key (the MCP
  fixed, the key shown once, then revoked), and a phone width. Four things found there are
  fixed: the Open square drew no icon, Take off of a person's only MCP sent the page to People and
  lost its Undo, the table drew no empty state when the last MCP left, and the phone menu opened
  past the screen's left edge. Open ones are in TODO.md.

## Guessed

- Take off has no tick "Revoke their keys on it too": neither gervaz's question nor core's `Ask`
  has one (ADR 0033). Their key on the MCP stops on its next call anyway.
- A master is never on a list, so a master's page has only New key, for themselves.
- Being on an MCP's list makes a site user a person of People.

- The why of a held tool is the site's cap for a caller with no user (FRICTION.md).
- A pick of an open MCP that is gone from the catalogue reads "No longer open to anyone", not
  "Not offered": both are true, the first says what a stranger gets.

## Next

- Blog's and Document's `HubTools` (mishka_blog#92, mishka_document#93) must be merged before a
  real site offers any open tool.
- Hands-on check as a master and a site admin, and an agent with no key: TODO.md.
