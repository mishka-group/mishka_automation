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

## A workflow page plugs in its parts

Every place of a workflow page another extension may add to is a slot of the core's
`MishkaCmsCoreWeb.Live.Admin.PageParts`, on the mishka_installer event `"dashboard:page_parts"`. A page
draws its own tabs, columns and actions through the same call, so ours and a plugin's are one thing:

```elixir
tabs = PageParts.all("automation.workflow", :tab, %{actor: user, site_id: site_id, record: workflow})
tab = RecordPage.tab(tabs, params)          # ?tab=, an unknown one opens the first
PageParts.count(tab, workflow)              # the number beside it
PageParts.handle(actions, key, socket, params)  # an action pressed
<PageParts.part part={tab} id={"tab-" <> tab.key} record={workflow} context={context} />
```

A part is `PageParts.Part` (a guarded_struct): `key` (an extension's starts with its name and a
dot), `label` (`gettext_noop`), `order`, `permissions` (any one is enough), `component` or `render`,
`count`, `shown?`, `loads`, `handle`, `area`, `icon`, `tone`. A malformed part is dropped and
logged, a part the person lacks the permissions of is not drawn, and a plugin proves itself with one
line, `use MishkaCmsCore.Test.PagePartsCase, plugin: …, page: …, kind: …`.

| Page key | Slots |
|---|---|
| `automation.overview` | `:panel` (a block under the trust ladder, three to a row) |
| `automation.workflow` | `:tab`, `:header_action`, `:menu_item`, `:fact`, `:panel` (`area` left or right), `:banner` |
| `automation.workflow.runs`, `automation.runs` | `:column`, `:filter`, `:row_action`, `:header_action` |
| `automation.run` | `:tab` (of the step's record), `:fact`, `:panel`, `:header_action` |
| `automation.decisions` | `:tab` (of the deck), `:panel` (the right part of a card), `:card_action` |
| `automation.templates` | `:header_action`, `:setup_step` |
| `automation.step_type` | `:tab`, `:header_action`, `:fact` |
| `automation.settings` | `:section` |

Each key is a function of `MishkaAutomation.Events` (`workflow_page/0`, `runs_page/0`, ...): code
reads it from there, never spells it. A page's own forms and reads that no other page uses sit in
its area's `__page/` folder (`step_type/__page/` as `MishkaAutomation.StepType.Page.*`,
`template/__page/`, `workflow/__page/`), and its hooks in `lib/mishka_automation/hooks/`.

One workflow's own parts are registered by `MishkaAutomation.Hooks.WorkflowPage`: tabs
`overview` 10, `runs` 20, `versions` 30, `trust` 50, `settings` 60 (40 is the Triggers tab's), and
"More actions" `duplicate` 10 and `archive` 90 (20 to 80 are free, e.g. "Save as a template"). A
tab is a LiveComponent given `record` and `context`; it reads its blocks with `assign_async` and
`Panel.panel`, and the page hands it `retry: key` for a block's "Try again" and `changed: true`
when its workflow or runs change.

## A record page

One workflow, One run and One step type are drawn on `MishkaCmsCoreWeb.Live.Admin.RecordPage`:
`frame/1` (trail, title with `title_class={Components.serif_font()}`, pills, buttons, the "More
actions" menu, the underline tabs from `tab_links/4`), and `not_here/1` for a record the person
may not read or that is gone. Their addresses come from `MishkaAutomationWeb.Routes`
(`workflow_path/2`, `run_path/1`, `step_type_path/1`); no page adds a route or a menu entry of its
own (`routes.ex` and `sidebar_menu.ex` hold every one).

A page of one site's record mounts `{MishkaAutomationWeb.RecordSite, kind}` before the core's `AdminSite`: a master
opens it whatever the top bar's pick is, All sites too, and it works as that record's site. It says whose it is with
`Components.site_label` and `@whose`. Nothing of another site opens for a site admin: it is not there.

## A list on All sites

A master on All sites sees every site's rows, never "pick a site":

- each row names its site (`Components.site_label`, or the Site column of a table with columns);
- the resource takes the fragment `MishkaAutomation.Resources.Fragments.SiteFilter` and the table's template draws it, so
  the list can be kept to one site; the page keeps `site` in its address (`MishkaAutomationWeb.PageFilters`);
- a page that is more than one table, a drawer or a window takes its site from
  `MishkaAutomationWeb.Control.SitePick` (`told:`), and acts as `MishkaAutomation.Scope.on_site/2` says;
- an action on a row takes the site from the row's record, never from the browser.

`test/mishka_automation_web/all_sites_pages_test.exs` opens every admin page as a master on All sites and fails when one
asks to pick a site. A new route names the address it is tried at there.

## One step type and the link to it

A step's type name links to One step type (#63) wherever a page shows it (the builder's Step tab,
One workflow's step drawer, One run's step record): `MishkaAutomationWeb.Routes.step_type_path(key)`,
or the component `<MishkaAutomationWeb.StepType.Parts.type_link key={step.type} />` (its label in
`inner_block`, the key when empty). Add `?tab=form|used|hooks` with
`RecordPage.tab_path(Routes.step_type_path(key), %{}, "form")`. Any key opens: one no plugin brings
is a missing step type, never an error. The page reads `MishkaAutomation.StepType.Page.Record.of/2`; a
step type off on a site is `MishkaAutomation.StepTypeSwitch` (`StepType.usable/1` for a library,
`StepType.off_keys/1` for a check).

## The table of runs

The Runs page (#29) and One workflow's Runs tab (#56) draw one table, `MishkaAutomationWeb.Run.Table`:
`parts(page, context)` once on mount (`"automation.runs"` or `"automation.workflow.runs"`), the address
through `UrlNames` with `Run.Table.names/0` and `Run.Table.params/2` (`workflow` keeps it to one
workflow), and `<Run.Table.table id= current_user= url_state= parts=>` with the page's filter row in
`:filters` and the heading's line in `:head`. The page answers `"clear"` and `"runs_row_action"`
(`Run.Table.handle_row_action/3`). A plugin's filter is drawn in the filter row and filters the read
on `automation:runs:filters`. A file a page hands the browser is the core's
`MishkaCmsCoreWeb.DownloadController.route/4` in `routes(:admin)`: the record read under its
resource's own policy as the signed-in user, its file from a `{module, :file}` function
(`MishkaAutomation.Run.Export.file/1`), opened in a hidden frame or a `download` link.

One run (`Runs.Show`) is the model of a record page that follows a moving record: one read for the
page (`MishkaAutomationWeb.Run.Page.read/2`), its blocks worked out from it without another query,
its step record's tabs as `automation.run` `:tab` parts, and every live burst read once with
`LivePage.soon/2` plus the lines after the last `seq` it holds (`RunEvent :after_seq`).

## Templates and their setup

A template is a plugin (`MishkaAutomation.Template`, kind `:templates` of `MishkaAutomation.Plugins`,
event `automation:templates`) or an entry a plugin adds on that event, such as a row a person saved
(`MishkaAutomation.SavedTemplate`, added by `MishkaAutomation.Hooks.SavedTemplates`; ADR 0009). The
Templates page reads both through one function, `MishkaAutomation.Template.list/1`, as
`MishkaAutomation.Template.Page.Entry` (a gervaz table lists only rows of one resource, and the
plugins' templates are not rows). A template's questions are its guarded_struct, drawn as one gervaz
`:key_map` form (`MishkaAutomation.Template.Page.AnswersForm`) the way a step's settings are; shared
questions (who approves) live in `MishkaAutomation.Template.Questions`. A template never holds a
secret: a step names a connection, and `needs/0` lists it so the page asks to connect it.

The setup panel (`MishkaAutomationWeb.Template.Setup`) is one LiveComponent; the page hands it its
forms' messages and its try's run topics, and puts its step in the address. Its try is a real
sandbox run, so the draft is made first as a try (`template_try`) and kept by "Create the workflow"
(`MishkaAutomation.Template.Page.Try`); a try left for another card is dropped with its runs. Another
extension adds a block to a step of the panel with a `:setup_step` part whose `area` is `pick`,
`connect`, `fill` or `try`, given the chosen `Entry` as `record`.

## A part of the Settings page

A Settings part is a LiveComponent on `automation.settings`'s `:section` (Connections 20, Triggers
30, Limits 50; `MishkaAutomationWeb.Settings.Parts`). The page hands it every message it does not
answer itself as `send_update(component, id: "settings-section", heard: message)`: its gervaz
forms' and tables' messages and the broadcasts its table follows. A part asks a question with
`send(self(), {:settings_ask, confirm, fun})` and opens or closes a window it draws with
`send(self(), {:settings_window, :open | :close, id})` (`MishkaCmsCoreWeb.Live.Admin.Windows`, so
closing a window whose form holds changes asks first). A part whose form sits on the page, not in a
window, adds its form id's prefix to the page's `Windows.attach(outside: [...])`, as Limits does.

## A shared resource grows by a fragment

A page's additions to `Workflow`, `Run`, `Wait`, `StepRun` or `Version` (attributes, actions,
calculations, its gervaz table) go into its own Spark fragment in `resources/__fragments/`, and the
resource gains one line in `fragments: [...]` under a comment with the track's letter. The only body
edits are policies that must change, said in the commit.

## Live topics

A page follows the topics `MishkaAutomation.Topics` names, never a spelled topic:
`Live.follow(socket, &Topics.runs/1)` (`MishkaAutomationWeb.Live`), or `Live.tables/4` with gervaz
tables. They keep the page's reads a second apart, so no counter moves faster; the core's
`LivePage.follow/3` alone is only for a page that reads through `Live.Refresh`
(`live_everywhere_test.exs` holds this).

| #76 name | `Topics` | Topic |
|---|---|---|
| `runs` | `runs/1` | `automation:run[:<site>]:created\|updated` |
| `run:{id}` | `run/1` | `automation:run:<id>`, `automation:step_run:<id>`, `automation:branch:<id>`, `automation:run_event:<id>` |
| `workflows` | `workflows/1`, `workflow/1` | `automation:workflow[:<site>]:created\|updated\|destroyed`, `automation:workflow:<id>`, `automation:version:<id>:published` |
| `cards` | `cards/1` | `automation:wait:<site>:changed` |
| `signals` | `signals/1` | `automation:signal:<site>:created` |
| `triggers` | `triggers/1` | `automation:trigger:<workflow_id>` |
| `step_runs` | `step_runs/1` | `automation:step_run[:<site>]:created\|updated` |
| `connections` | `connections/1` | `automation:connection[:<site>]:created\|updated\|destroyed` |
| `step_type_switches` | `step_type_switches/1` | `automation:step_type_switch:<site>:changed` |
| `block_rules` | `block_rules/1` | `automation:block_rule:<site>:changed` |
| `projects`, `members`, `people` | `projects/1`, `members/1`, `people/1` | `automation:project:<site>:changed`, `automation:project_member:<site>:changed`, `automation:people:<site>:changed` |

A message for a row on screen is handed to its table (`LivePage.heard_row/4`), anything else reads
the counts once (`LivePage.soon/2`). "Pause live" is `LivePage.live_toggle/1` and `live_band/1`:
`follow/3` answers their buttons, `heard_row/4` holds what arrives meanwhile and Resume applies it
once. A countdown is `LivePage.countdown/1` (the end sent once, the core's `Countdown` hook ticks
it); Copy is `LivePage.copy/1`.

## What is AI-only is hidden

`MishkaAutomation.Settings.Features.on?(:spend | :evals | :checks | :chat | :assistant | :knowledge)`, all
off but `:evals`, whose pages are built (#329): a hidden part has no markup, no tab, no column and no dead link.

## Generic pieces in mishka_cms_core (hard rule 3)

These are what every extension's admin page needs. Use them; when a generic piece is still missing,
write it in the page's own parts module, mark it `# core:` in the handoff, and the integrator moves
it to the core PR:

| Piece | In the core |
|---|---|
| Site pick on mount, Site cell | `MishkaCmsCore.Accounts.AdminSite`, `SiteCell` |
| Live page, pause live, countdown, copy | `MishkaCmsCoreWeb.Live.Admin.LivePage` |
| Parts another extension adds | `MishkaCmsCoreWeb.Live.Admin.PageParts`, `MishkaCmsCore.Test.PagePartsCase` |
| Record page frame, tabs in the address, not here | `MishkaCmsCoreWeb.Live.Admin.RecordPage` |
| A block that reads by itself, with "Try again" | `MishkaCmsCoreWeb.Live.Admin.Panel` |
| Window, drawer, discard guard | `MishkaCmsCoreWeb.Live.Admin.Windows` (`drawer/1`, `open(socket, id, :drawer)`) |
| A question before the page is left with changes in a form | `MishkaCmsCoreWeb.Live.Admin.Leave` (`attach(params: ["tab"])` names what of the address draws a form) |
| Confirm, a reason, a word to type | `MishkaCmsCoreWeb.Live.Admin.Ask` (`reason:`, `answer:`) |
| Address names, picked rows | `UrlNames`, `Picked` |
| Sidebar count | `MishkaCmsCore.Sidebar.Counts` |
| Design blocks (stat tile, pill, chips, lane, step bar) | `MishkaAutomationWeb.Components` holds Automation's copy until the core has them |

Checked 2026-12-02 against the core's admin helpers.
