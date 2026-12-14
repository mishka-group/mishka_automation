# 26. The hub's tools are derived from the Ash resources

2026-12-13. #197 stage 3 (#200). The plan asks for the whole CMS behind the hub: every action an
admin page runs, for every extension, without writing a tool for each by hand.

## Why

Until now a tool reached the hub only when someone wrote it: an operation on
`"agent:operations"` or a map on `"hub:tools"`. The core and each extension hold hundreds of
actions, and a hand-written list drifts from them: an action added to a resource stays out of
reach, one renamed leaves a tool that fails. The resources already say everything a tool needs:
the action, its inputs, its type, whether it has a master twin, its policies.

## The decision

1. **One source of derived actions, in the core.** `MishkaCmsCore.Agent.Actions` (`"agent:actions"`)
   reads each plugin's domains and answers one map per action: `name`, `resource`, `action`,
   `master_action`, `type`, `group`, `open_to` (`:staff` or `:master`), `rule`, `rule_when`,
   `summary` and `app`. A plugin skips an action with a reason and declares a rule for one. The
   hub reads the maps; it does not walk the resources itself.
2. **A hand-written tool wins.** An operation or a `"hub:tools"` map whose name a derived map
   also has replaces it whole, with its own summary, permissions and facts. Writing a tool by
   hand stays the way to shape one.
3. **The staff rung and the action's policies, not a permission list.** A derived tool has no
   `needs` (`derived: true`): staff find it, and the action's policies decide each call, run with
   the caller as actor on every call. A site user never finds one; a tool of a resource with no
   tenant, or with only a master's twin, is `open_to: :master`.
4. **The map's rule is a default.** `rule` (`:ask`, `:person`, `:never`) joins the rules as one of
   the plugin's (`Hub.Rules`, source `:plugin`): the site may make it stricter, never looser
   (ADR 0023). `rule_when` (the field values the rule is about) holds only when the call's input
   matches (ADR 0030 point 3).
5. **Built once, kept until a plugin changes.** The catalogue builds every tool once and keeps
   them in `:persistent_term` with a stamp of the modules and plugins of the events it reads;
   each read compares the stamp, so a plugin started or stopped changes the hub at once, with no
   query and no process. Two thousand tools build in about a tenth of a second; a read of the
   kept tools takes microseconds.
6. **A full list stays bounded.** A `:full` group's `tools/list` over its token budget
   (`Hub.Protocol.Full.budget/0`, by default the window the hub page measures against) names
   only the fixed tools, as search mode does (ADR 0021), and `find_tools` says why.

## What it costs

- The `read` group grows with every derived read (131 for a master in the test suite, 102 for a site admin), far over a
  small model's window, so it is searched, not listed, and the hub page draws it so (ADR 0030 point 8).
- A derived tool's summary is the action's description: an action with none reads as its name.
- A staff member without the permission an action's policy wants does not find the tool when
  the policy certainly refuses them (ADR 0030 point 4); a policy the catalogue cannot read
  without a query still decides only when the call runs.
