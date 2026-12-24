# 27. A master acts through the master twin and names a site with an option

2026-12-13. #197 stage 3 (#200). The hub keeps one address per site (ADR 0021), and a master
must still reach every site's records, as the admin lets them.

## Why

The CMS writes each site action with a `master_` twin, held to a master by the core's
`TenantContext`, which runs with no tenant: a read that skips the tenant, a create that names its
site. A master who runs the site action is refused (it needs a tenant the master has not got as
their own), and a site user who runs the twin is refused too. An address per site per master
would multiply the addresses; a second set of tools for masters would double the lists.

## The decision

1. **One tool, two actions.** A tool carries `action` (the site's) and `master_action` (the
   twin). The door runs `master_action || action` for a master and `action` for anyone else;
   a tool with only a twin is refused to a site user ("Only a master runs this tool.") and never
   offered to one.
2. **The site of the address, or the `site` option.** A call acts on the address's site. A
   master may add `site` beside `limit` and `offset`: the site's lower-case UUID or its host,
   checked strictly as ADR 0025 checks every option, and it must name a site of this CMS (the
   core's site state, no query). Anyone else who sends it is refused by name, `{:refused,
   :site}`, with one warning and a `refused` row, so a site user learns it is not theirs to send.
3. **The twin gets the site as the admin's master form gives it.** A twin read is filtered to the
   site (`site_id eq`); a twin create gets the site in its site field, which `describe_tool`
   leaves out for a master and shows `site` instead. A twin update or destroy by id acts on the
   record's own site, read through the twin's `master_` read, as the master's form in the admin
   does; a call that names a `site` is refused when the record is another site's (#201).
4. **A tool with no twin runs as the master acting in the site.** The actor is
   `MishkaCmsCore.Accounts.AdminSite.acting/2` (the master with that `site_id`, still marked a
   master), so an extension that reads `actor.site_id`, as File seller's actions do, works in the
   call's site. A twin runs with the master as they are, and a site user's actor is never changed.
5. **A twin that cannot find its record is not run.** A twin update or destroy reads its record with
   no tenant, so the resource needs a `master_` read. Most of Automation's resources have none:
   their records belong to one site and are read only there. For those a master runs the site
   action as in point 4, on the address's site or the one `site` names, and finds no record of
   another site (#266). So does every generic action (a component's duplicate, a version's restore,
   the site settings' save): its twin takes the site as one more argument, writes every site's when
   the call leaves it out, and finds the record its arguments name on any site, so the door could
   not hold it to one. `master_tools_test.exs` walks the whole catalogue for a changing tool a
   master could never run.
6. **A run stays on its own site.** A call from inside a run (a step's tool, an agent's) acts on
   the run's site whoever the run acts for: `site` names no other, and a twin's record by id is
   read first and refused when it is another site's (#266). A resource with no `master_` read whose
   own read may run with no tenant (a skill) is read with that one. `master_tools_test.exs` walks
   the catalogue for a changing twin the door cannot hold to one site.
7. **Judged on both sites.** A call that names another site is judged again on that site (its
   tools turned off, its Never, its rules) and the stricter verdict holds. A call that ran is
   logged on the site it acted on.
8. **A question belongs to the site it would change** (2026-12-24). A call that names another site and
   asks first has its row and its card there: that site's Decisions, bell, counts and log show it, by
   its own hours. The agent asks how it stands on the address it asked on, and what may wait for one
   key and one person is counted over every site by the address's limits. Before, both stayed on the
   address's site, where nobody of the changed site saw them.

## What it costs

- A master's twin update or destroy by id that names no `site`, from outside a run, acts on the
  record's own site, whichever it is. One that names a site, or comes from a run, costs one read
  more (#201, #266).
- What is every site's (the settings, kits and components of no site) is changed in the admin by a
  master, not through the hub's generic actions.
- A dry run picks the same action and site as the call, so a master's dry run of a twin update
  shows the record of any site.
