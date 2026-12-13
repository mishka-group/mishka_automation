# 28. A built-in MCP is turned off per site by a setting

2026-12-13. #197 stage 6 (#198). The owner asked: "we created these, am I right? so why could we
not delete it or inactivate it?". The built-in MCPs (`all`, `read`, `content`, `dev`, `account`)
are groups declared in code on `"hub:groups"`; a made MCP is a row (ADR 0022) and has its own
Pause and Delete.

## Why

A site that does not want agents on one of the built-in addresses had no way to close it: the
address answered for every key of that group. A built-in MCP cannot be deleted, since code
declares it again on the next start and other code (keys, rules, the default key group) names it
by its key. What a site needs is to stop it answering, and to start it again.

## The decision

1. **Turn off, never Delete.** A built-in MCP has "Turn off" and "Turn on", on its card on the
   MCPs page and in the head of its own page, for holders of
   `admin:dashboard:automation:hub:manage`. The card says "Built in: it can be turned off, not
   deleted." An off card stays on the page, muted, with the state "Off", so it can be turned on
   again from where it was.
2. **A setting, no column.** The state is `automation.hub.group_off.<key>` in the CMS settings
   (`Hub.Settings.group_off?/2`), read from the settings memory, so the door asks no query. A
   site's value wins over All sites' in both directions: a master may turn one off for every site
   and a site may turn it on again for itself, or the other way round. The prefix is registered
   on `"settings:register"` with the hub's manage permissions, so only those may write it.
3. **One filter, in the catalogue.** `Catalog.asked/2` leaves an off built-in out, so the door
   answers its address 404 for every key and sign-in of that group. `Catalog.groups/0` with no
   site stays whole, so pages, Limits rows and the MCP page still find an off built-in to draw
   and to turn on; `holder/2` still finds the group that holds a key.
4. **An Ash action with a line.** `ToolChange :hub_group` (`switch_hub_group/4`) writes the
   setting in its own transaction and leaves an activity line ("The built-in MCP {key} was turned
   off/on.") with an optional why; it is an agent rule (`rule :hub_group, :person`). It refuses a
   person of another site, a key that is no built-in group, and turning off the site's default
   key group (`automation.hub.key_group`): new keys start there, so a developer picks another
   first.
5. **Ask first, with the count.** Turning off asks, and on one site names how many live keys and
   sign-ins wait (`Hub.Numbers.by_group/3`). On All sites it counts nothing and says that every
   site that does not set its own stops answering, and to pick a site to see its keys: the page
   never draws numbers it did not read.
6. **Live.** `Settings.Store` broadcasts `{:automation_settings, site_id, key}` on the site's and
   All sites' topics; the MCPs page and an MCP's page read again on it, so another tab follows.

## What it costs

- A key of an off group stays a live key: it answers again as soon as the MCP is turned on. The
  question says so ("it waits"); revoking is the Keys tab's job.
- The All sites value lives in the settings memory (ETS), which a test's sandbox does not roll
  back: tests that turn a group off delete it in `on_exit` (FRICTION.md).
