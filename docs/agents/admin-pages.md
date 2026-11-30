# Admin pages: how they are built, and what goes to the core

Every Automation admin page follows one shape, the one the Mishka extensions share. Read this before
building a page; the page's own issue (#27–#79) says what is on it.

## The shape

- **The resource declares the table** in its `mishka_gervaz do table … end` block: `identity`,
  `source` (`read {:master_read, :read}`, `preload master: [:site]`), `columns`, `filters`,
  `bulk_actions`, `realtime`, `pagination`, `url_sync`, `empty_state`, `error_state`, and
  `presentation do template …; ui_adapter MishkaCmsCoreWeb.UIAdapters.Admin end`.
- **The design lives in a custom gervaz table template** (`MishkaGervaz.Table.Behaviours.Template`:
  `render/1`, `render_item/1`, `render_empty/1`, `render_loading/1`, ending with
  `Templates.Shared.render_overlays/1`). A second view (the Board) is a second template in
  `switchable_templates`. Tables keep the core's UI adapter; `MishkaAutomationWeb.UIAdapter`
  overrides only what the design's icons and buttons need.
- **The page is thin**: `use MishkaCmsCore.ExtensionLiveView`, the core's site pick on mount, URL
  state through `MishkaGervaz.Table.Web.UrlSync.decode/3` into `@url_state`, the table as
  `<.live_component module={MishkaGervaz.Table.Web.Live} …>`, toasts through `MishkaGervaz.Toast`.
- **Sites:** a master picks the site in the core's top bar switcher
  (`MishkaCmsCore.Accounts.AdminSite`); on one site the page acts as that site's admin, on All
  sites it shows every site's rows, and each row then shows its site (a Site cell visible only to a
  master).
- **Live:** the table's `realtime` follows its resource (`<prefix>:created | :updated |
  :destroyed`, the blog's convention) and `also` the resources that change its rows (a workflow's
  runs); a broadcast for a row not on screen refreshes only the counts.
- **Bulk and row actions:** gervaz `bulk_actions` call the resource's update actions (bulk-ready
  code interfaces); a confirm comes first where the page's issue asks.

## Generic pieces that belong in mishka_cms_core (hard rule 3)

These are not Automation's: they are what every extension's admin page needs, and the core already
holds their base (`AdminSite`, `UIAdapters.Admin`, `CardChrome`). Add each to the core on the open
core PR when a page first needs it, then use it here, never a copy:

| Piece | What it does |
|---|---|
| Site pick on mount | wraps `AdminSite.chosen/1` / `acting/2`: one site acts as that site's admin, All sites keeps every site; re-mounts on the pick's topic |
| Site cell | `shown?/1` (a master) and the row's site name, for a Site column or a row template |
| Live page | follow a site's (or every site's) topics; hand a row's broadcast to the table, refresh counts for the rest, debounced |
| Windows and confirm | open and close a gervaz window, ask before an action, guard a form with unsaved changes |
| Table template base | `features/0`, `default_options/0`, and "this row just arrived" (`Shared.arrived?/1`) for the glow |
| Design blocks | stat tile, segmented control, tabs, pill, chip, empty block, skeleton rows, table footer: `MishkaAutomationWeb.Components` holds Automation's copy until the core has them |

Checked 2026-11-30 against the Mishka extensions' admin pages (patterns only).
