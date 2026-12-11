# 19. A master-only list of sites is picked by name on Automation's Settings page

Issue #127 (2026-12-11).

## Why

"Sites that may write Elixir" (`MishkaAutomation.ScriptLanguages.sites_key/1`) is a core setting of
type `:list`, scope `:master`. The CMS's settings page draws a `:list` as one text box of values
separated by commas, so a master had to find and type each site's id, and saw ids, never names.
The owner's rules say a list that can pass about twenty items is searchable and paged, and a
master always sees site names. The core settings page has no site picker, and teaching it one is
core work for a list only Automation keeps.

## The decision

1. **The setting stays the core's.** The definition, its validation (`site_ids?/1`) and its key
   are unchanged, so the gate (`ScriptLanguages.on?/2`) still reads it from the settings cache, no
   query. It gains `visible: false`, so the CMS's settings page no longer draws it as typed ids.
2. **Automation draws it.** The Settings page has a Script languages part
   (`MishkaAutomationWeb.Settings.Scripts`, a page part like the others). For each language that is
   not on by default, a master gets one gervaz form (`MishkaAutomation.Settings.SitesForm`, its `list` `"script:<language>"`)
   whose field is a `:relation` in `:search_multi` mode over the active sites
   (`MishkaAutomationWeb.Pickers.sites/2`): it searches by name and reads one page at a time.
   Saving writes the list for every site through `MishkaAutomation.Settings.Store.put/4` as the
   master, so a site admin can neither see the form nor save it.
3. **A site admin reads, a master chooses.** A site admin sees whether their site may write each
   language and that a master chooses the sites.

Any other setting that keeps site ids follows the same way, through the same form with a `list`
of its own. "Sites that may run workflows in memory" (`MishkaAutomation.Memory.sites_key/0`, #142)
does since 2026-12-11: `visible: false`, the list `"memory"`, on the Memory runs part
(`MishkaAutomationWeb.Settings.Memory`). The other Automation and core `:list` settings hold
languages, frame origins, sitemap paths, permissions and addresses.
