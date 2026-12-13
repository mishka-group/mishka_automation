# Handoff: the catalogue reads derived actions; a master acts through the twin (2026-12-13)

Branch `stage3-catalog` in the worktree `_wt_stage3`, on master `dcfb72de`. Not pushed. Issue
#200 (plan #197, stage 3). ADRs 0026 and 0027.

## Done

- **Derived tools.** `Hub.Catalog` reads `MishkaCmsCore.Agent.Actions.all/0` (`"agent:actions"`)
  beside the operations and `"hub:tools"`; a hand-written tool of the same name wins whole. A
  derived tool has `derived: true` (no `needs`: staff find it, the action's policies decide),
  `open_to` `:staff` or `:master`, `master_action`, `rule` and `rule_when`.
- **Built once.** The tools are kept in `:persistent_term` with a stamp of the five events'
  modules and plugins; a plugin started or stopped rebuilds them on the next read.
  `Catalog.forget/0` drops them; `Catalog.built_event/0` reports each build. Two thousand tools
  build in about 0.1 s with no query; a kept read takes about 12 µs.
- **Master twin and `site`.** `Tool.for_caller/2` hands a master the twin; `Hub.Call`'s new step
  3 reads `site` (UUID or host, strict, from the site state), refuses it from anyone else
  (`{:refused, :site}`, one warning, one row), judges the target site too and keeps the stricter
  verdict. A twin read is filtered to the site, a twin create gets the site field (hidden from
  `describe_tool`), a twin update reads through `master_read`. A tool with no twin runs as
  `AdminSite.acting(master, site)` so `actor.site_id` is the call's site (File seller's note).
  The dry run picks the same.
- **Rules.** A derived tool's `rule` is a plugin rule in `Hub.Rules` (stricter only);
  `rule_when` is carried, not read.
- **Bounded full lists.** `Hub.Protocol.Full.budget/0` (`:hub_full_budget`, default the page's
  32,000-token window): over it `tools/list` names only the fixed tools and `find_tools` says so
  in a `"message"`.
- **Builder.** `content_tools_test`'s builder tests turn agents on with
  `MishkaCmsBuilder.AgentAccess.turn_on/3` first, and test the off case; `Hooks.BuilderAgentConnect`
  adds the site's `content` MCP address to the Assistant tab (`"builder:agent:connect"`).
- **MCP page.** The Calls tab reads `HubCall.keep_days/0`; the Connect tab says "Pick a site to
  see its address" and offers nothing to copy when the address is not known.
- **Test kit.** `HubToolCase.on_site/2` and `assert_site_refused/1`; `test/support/hub_ledger.ex`
  is a test extension whose tools are all derived.

## Open

- TODO.md: `rule_when` (#201), a twin update by id not held to `site` (#201), derived tools found
  by staff who cannot run them (#201), the page still drawing the `read` group as listed in full
  (#199).
- Not checked by hand in Chrome against :4030.

## Gotchas

- The builder sibling carries another lane's uncommitted `plugins/agent_actions.ex`: counts of
  derived tools include its 20 builder actions (FRICTION.md).
- A twin update through Ash AI reloads with the primary read, which needs a tenant: the twin must
  set the record's site as tenant (`require_atomic? false`), as the core's do.
- A test that watches a build calls `Catalog.forget/0` first: the tools may already be kept.
