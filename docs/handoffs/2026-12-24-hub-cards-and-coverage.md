# Handoff: the hub's cards, its coverage and an extension on one page (2026-12-24)

What an agent asked for and a person approved, and what the hub says when it cannot. The decision
is ADR 0061; `docs/mcp-hub.md` says it for a caller, `docs/hub-security-review.md` holds each fence
with its test.

## Done

- **A yes belongs to the record as the card showed it** (`Hub.Seen`, `Changes.AsShown`,
  `Hub.AskedCard.look_again/1`): the record is compared at the yes and again in the write's own
  transaction. A changed one is drawn again with the values of now. A yes lasts 24 hours, or the
  hours of `automation.cards.yes_lasts`, and works once.
- **A card a person can read**: the part of a long text that differs, a workflow in words
  (`Workflow.InWords`), the site it happens on, permissions by their names, and which values are
  hidden and why (`Tools.Handed`).
- **Waiting cards have a limit**, 20 for a key and 50 for a person, two settings of a site; none is
  dropped, one more is refused in words (`Hub.Asked`).
- **A read's options of any shape** are taken or refused in words (`Hub.QueryFields`,
  `Hub.Tool.arranged/2`).
- **A script's call** keeps its script, sealed, and the drawer opens it with the calls it made
  (`HubCall.script`, `script_id`).
- **A server that cannot be read** ends unreachable with the reason; an address not found is named.
- **A key its door would refuse is never made**: a person an MCP does not let in, built in too, is
  refused under "It acts as" with the way out (`Validations.HubGroup`).
- **A paused server's tool** says it is paused and who turns it on, only to a caller who has the tool
  (`Catalog.paused/3`); a server's page says how many answers failed and at which one it stops.
- **From a terminal** (`docs/mcp-hub.md`): each command was run once against a local site.
- **Every page of the sidebar has its tools** (#205): `coverage_test` holds one line for each menu
  key.
- **An extension on one page** (#356): `docs/plugin-in-one-page.md`, the code of `OutsideShop`.

- **A card stands on the site its call changes** (ADR 0027 point 8), and a refusal's reason reaches the
  agent (`rejected`, with the person's words).
- **A script hands on what it read**: an empty list stays one (`Script.Tables`), every refusal has its
  word (`Hub.Error.code/1`), and a tool that waits does not use the script's time.
- **A theme between two sites of one CMS** goes with `from_site`, never through the agent
  (`Theme.Source`).

## How it is held

`hub/seen_test`, `hub/cross_site_card_test`, `script/tables_test`, `hub/theme_tools_test`, `hub/waiting_cards_test`, `hub/readable_cards_test`, `tools/handed_test`,
`hub/call_arguments_test`, `hub/coverage_test`, `hub/lua_test`, `hub_call_drawer_test`,
`outside_shop/one_page_test`, `knowledge/sdk_boundary_test`.

## Open

- A host that takes this needs `mix ash.codegen` and a migration: `script` and `script_id` of the
  call log.
- A card asked before the update has no marks: it runs as before, until its hours end.
- The card is compared when a person presses yes, not live while it is open.
- What a generic action answers (`builder:document:read`) is not cut to the size limit.
- The archived sites' reads refuse every call of a master (#352).
