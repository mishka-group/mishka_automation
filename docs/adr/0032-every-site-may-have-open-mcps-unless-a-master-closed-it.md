# 32. Every site may have open MCPs unless a master closed it

2026-12-18. #188, owner item 4. Amends ADR 0024 point 1.

## Why

ADR 0024 was built on the plan's proposed answers: a master had to put a site on a list
(`automation.hub.open_sites`) before any admin of it could make an MCP open to anyone. The list was
empty by default, so the "Anyone, with no sign-in" card was off on every site until a master
found the Settings part. The owner has now answered: a site admin makes these too, and they may
hold only tools that truly need no permission.

## The decision

1. **The master's lock turns round.** The setting is `automation.hub.closed_sites`
   (`MishkaAutomation.Hub.Open.closed_key/0`, scope `:master`, default `[]`): every site may have
   open MCPs unless a master put it on the list. `ToolChange :closed_sites`
   (`MishkaAutomation.close_hub_sites/3`) keeps it, master only, one activity line a change.
   Closing needs no why (it tightens); taking a site off the list needs one (it loosens). The
   door answers 404 for a closed site from the next request, from memory. The ceilings stay.
2. **Who may make one is whoever may make any MCP**: a holder of the hub's manage area on their
   own site, a master on any site. No new permission.
3. **What stays the wall.** The tool's extension declared it `open_to: :anyone`; the catalogue's
   `Tool.open_problem/1` finds nothing, now also `:no_policies` (a resource without
   `Ash.Policy.Authorizer`) and `:refuses_nobody` (a read whose policies certainly forbid a
   caller with no user, `Hub.Reach.refused?/2`); the read runs with `actor: nil` under the
   action's policy; it only reads, only named fields, with a why kept on the activity log.
4. **One offer.** `Hub.Open.offer/1` answers what a site may put into an open MCP and what it
   holds, with why; the New MCP picker draws it and `Validations.HubMcpOpen` takes only it.
5. **Forged rows prove it.** `test/mishka_automation_web/hub_open_forged_test.exs` and
   `MishkaAutomation.Test.HubOpenCase.forge_open!/2` write an open MCP past every validation and
   prove a stranger still reaches only the tools open to anyone.

## What it costs

- The master's consent before the fact is gone: a site admin alone can publish a public read.
  Masters are told after the fact instead (a bell message when a site opens an MCP to anyone),
  and a plugin on `"hub:open_gate"` may refuse a save (a hosting plan without open MCPs, a
  company where only a master opens one, an approval step).
- A new site may have them from its first minute. An install that wants the opposite uses the
  event.
- The minute job (`HubCall :flush_open`) now walks the node's sites in memory
  (`SiteState.stream/0`) less the closed ones, not a short list.
