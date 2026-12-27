# 23. A hub rule only caps, and the strictest wins

2026-12-13. The owner's ask on #193 ("use mishka_installer, even prevent an action or make something
just read-only, integrated with Ash"), the owner's two decisions in its comment (the Ash DSL and its
check stay in Automation; an "Only a person" tool answers the agent with its line), and the stage 0
spike on #193.

## Why

What an agent may see, change or never do was decided in four places that did not know each other:
the card's boxes (`risk == :read`), four fixed sentences under "Only a person", the site's Runs alone /
Asks first / Never, and three `if`s in the catalogue (the key's `read_only`, the group's
`reads_only`, staff or not). A plugin, an admin or an Ash action had no way to say "never" or "read
only here", and the card could say one thing while the door did another.

## The decision

1. **One shape.** `MishkaAutomation.Hub.Rule` (a guarded_struct): `tool` (a name, a prefix such as
   `blog:*`, or `*`), `risks` (`[]` is every risk), `cap` (`:ask`, `:read_only`, `:person`,
   `:never`), `line` (what a person reads), `scope` (`site_id`, `group`, `client_id`, `who`, `via`)
   and `source`, set by the hub, never by whoever declares the rule. There is no value that allows:
   `:alone` is only ever a verdict.
2. **The strictest wins, with no ranking between sources.** The base is the site's own choice,
   else All sites', else the tool's default (a locked tool keeps its default). Every rule that
   matches can only take away: the verdict is the maximum on `alone < ask < person < never`, where
   `:read_only` is nothing for a tool that reads and `:never` for any other. So the result does not
   depend on the order of plugins or saves, and adding a rule never loosens it. The order
   Ash, hub, master, site, MCP, key, plugin only names the reason when two are equally strict.
3. **Who may take a rule away.** An Ash rule or one of the hub's own (`:hub`): a change of the code.
   A master's rule on All sites: a master. A site's rule: a holder of the hub's manage area on that
   site, or a master. An MCP's or a key's rule: whoever may edit that MCP or key. A plugin's rule:
   stopping the plugin. Taking a rule away loosens, so it needs a reason, and it is one
   `MishkaAutomation.ToolChange` row in the write's own transaction.
4. **Where they are kept.** A plugin's on `"hub:rules"` (plain maps, no dependency on Automation);
   a master's and a site's as rows of `MishkaAutomation.HubRule` (one a rule, a site's or, with no
   site, All sites'; on `AshArchival`, so a rule taken away can be put back), read through
   `MishkaAutomation.Hub.Rules.Kept`, an ETS table per node that reads every scope at once the
   first time and a changed scope alone after its change (no query on a call; All sites' and the
   site's are added together, never merged key by key). They were kept in the setting
   `automation.hub.rules` until 2026-12-14. The hub page draws every rule that holds in one
   gervaz table: `MishkaAutomation.HubSiteRule` for a site or All sites and
   `MishkaAutomation.HubRowRule` for an MCP's or a key's Rules tab, two read-only resources on
   `Ash.DataLayer.Simple` with no table of their own, filled by `MishkaAutomation.Hub.RuleRows`
   from the rules already in memory (the place's own first, the locked ones folded under one
   row, tabs by where a rule comes from, a search, Edit, Take away, and under Archived Restore and
   Delete permanently, the CMS's own words for an archive). A kept rule
   that a locked one (an extension's, or All sites' for a site) already holds as strictly on
   every tool it covers is refused with why, since it would change nothing. An MCP's and a key's
   are rows of `MishkaAutomation.HubRule` too, with the row's `mcp_id` or `client_id`, kept in the
   same memory by scope (`{:mcp, id}`, `{:key, id}`) and read by the door with the MCP's group
   and the key's sign-in, so a request reads no more (they were arrays on `HubMcp.rules` and
   `HubClient.rules` until 2026-12-18); an Ash action's in its resource, through the Spark
   extension `MishkaAutomation.Hub.AgentRules`. A key's `read_only`, an MCP's `reads_only` and a
   caller who is not staff become rules of the same shape when they are read.
   One thing beside them loosens, and only for one key: its `live_alone` (ADR 0098) leaves out the ask
   that an extension's rule brings in because of the record a call changes.
5. **One reader.** `MishkaAutomation.Hub.Rules.verdict/4` decides for the catalogue (`for/2`,
   `find/3`, `describe/3`, `on_site/2`), the door and a workflow's tool step, and `box/2` for the
   hub card. A tool capped `:never`, or capped for a caller that could not see it anyway, answers
   `not_found`; a tool the caller could use but a rule keeps for a person answers
   `{:refused, {:person, line}}`, so the agent can prepare the work and ask (owner, 2026-12-13).
6. **Ash is the wall behind it.** `MishkaAutomation.Hub.AgentRules` adds, per rule, one policy
   `forbid_if {MishkaAutomation.Hub.Checks.Agent, cap: cap}` then `authorize_if always()`, put
   **first** on the resource. The check reads `context.shared.hub`, which only the door sets: with
   no hub it does nothing (a person on a page is never capped); `:person` and `:never` forbid;
   `:ask` forbids unless the door marked the call approved (`hub.approved`, set after a person said
   yes, or for a workflow step that already asked).

7. **The pages read the same reader.** The hub card's boxes (`Hub.Page.Agent`), a tool's "Rules on
   this tool" (`Rules.on/2`, strictest first) and the Library's lock (`Rules.cap/2`: the strictest
   rule that holds for every caller, so a looser Library choice is disabled, not saved and
   ignored), an MCP's Tools tab and both Rules tabs, and the consent page's list
   (`Catalog.for/2`): one verdict everywhere, so a tool is listed exactly when it may be called.
   An admin's rule is added through one gervaz form (`MishkaAutomation.Hub.RuleForm`) for the
   site, for All sites, or for one MCP or key (its `target`); a row's rules are saved through the
   row's own update (`Hub.Rules.Row`), so its policies and its announcement hold.
8. **The rule policy ends in `authorize_if always()`.** In Ash a policy that ends in an authorize
   can pass the action on its own, so the extension's verifier refuses a rule on an action no
   other policy of the resource covers: without that the rule's policy would be the only one, and
   it would let the action run for anyone. A verifier's error is a compile warning in Spark, so
   `--warnings-as-errors` fails the build.

## What the spike found (stage 0)

- The shared context reaches a check of the tool's action for create, update, destroy, read and a
  generic action called through `AshAi.Tools.execute/4`. A forbidden read answers an empty page,
  not an error, so the catalogue refuses a hidden read by name first.
- A nested action sees the hub only when its caller hands the context on
  (`Ash.Context.to_opts(context)`, `scope:`, Ash's own nested actions and `manage_relationship`). A
  nested call made with only `actor:` is not capped by the check.
- A `forbid_if` policy before a `bypass` still forbids; after it, the bypass skips it. So the
  transformer prepends its policy, and no validation or preparation is needed.
- mishka_installer broadcasts on `mishka:plugin:event`, not `mishka:plugin:<event>`: the plugin's
  record on `:start`, `:stop`, `:enable`, `:register` and `:unregister`, and `:purge_create` with
  the event's name after every rebuild. A page follows `"hub:rules"` there, with no process of ours
  forwarding it.
- One `Hook.call` cannot tell which plugin of the chain added a map, so a plugin's rule has the
  source `:plugin`, and the card says "An extension".
- A `"hub:checks"` plugin later in the chain can clear a `refused` an earlier one set; the door
  keeps the strictest of what it handed in and what came back, so a check only ever adds.

## Not chosen

- **A ranked order** ("Ash > master > site > plugin"): a rank lets the higher party switch off a
  lower party's safety rule, or lets installed code undo an admin's Never.
- **Calling each plugin of `"hub:rules"` on its own** to know its module: it steps outside the
  installer's chain, its order and its handling of a plugin that raises.
- **The DSL in the core**: the owner keeps it in Automation; the Blog and the Document declare
  their rules on `"hub:rules"`.
