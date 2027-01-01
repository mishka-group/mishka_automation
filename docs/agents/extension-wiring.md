# Extension wiring: how Mishka Automation joins Mishka CMS

Mishka Automation is a Mishka CMS extension like `mishka_document` and `mishka_blog`. It has:

- a `_web` side with its own routes;
- admin pages under `/admin/dashboard/automation`;
- an entry in the admin sidebar;
- an install button for each site.

All of these are mishka_installer plugins or core behaviours. The host and core never name this
extension, so removing the package removes everything it added. Read this page before adding a
page, a route, a menu entry or a plugin.

## Files to copy from

| Part | Copy from |
|---|---|
| Application and the `plugins/0` list | `mishka_document/lib/mishka_document/application.ex`; ours, `lib/mishka_automation/application.ex` (many events, grouped and commented) |
| Routes | `mishka_document/lib/mishka_document_web/routes.ex`; core's `MishkaCmsCore.ExtensionRouter` moduledoc |
| Sidebar and page permissions | `mishka_document/lib/mishka_document_web/sidebar_menu.ex`; `MishkaCmsCore.Sidebar`, `MishkaCmsCore.Sidebar.Item` |
| Install on a site | `mishka_document/lib/mishka_document/plugins/installer.ex` and `provision.ex`; `MishkaCmsCore.Runtime.ExtensionProvision`, `MishkaCmsCore.Install.Extensions` |
| An admin page | `mishka_document/lib/mishka_document_web/live/admin/dashboard/tag/` (`index.ex` + `index.html.heex`); `MishkaCmsCore.ExtensionLiveView` |
| A custom gervaz list | `mishka_blog/lib/mishka_blog_web/templates/post_card.ex`; `MishkaCmsCoreWeb.Templates.CardChrome` |
| Domain and repo | `mishka_document/lib/mishka_document.ex`, `repo.ex` |
| The test host | `mishka_document/test/support/` (`router.ex`, `endpoint.ex`, `conn_case.ex`, `data_case.ex`, `factory.ex`) |
| Top bar, status, checks, activity | ours: `lib/mishka_automation/hooks/topbar_search.ex`, `lib/mishka_automation/activity.ex`; the core's: `mishka_cms_core/lib/mishka_cms_core/layouts/topbar_needs.ex` and `sidebar_status_failed_jobs.ex`, `install/doctor_checks.ex` |

## The modules

```
lib/mishka_automation.ex                      MishkaAutomation: the Ash domain (MishkaGervaz.Domain,
                                              AshJsonApi.Domain), use MishkaGervaz.Messages
lib/mishka_automation/application.ex          plugins/0 + start/2 (below)
lib/mishka_automation/repo.ex                 AshPostgres.Repo; installed_extensions matches the host's
lib/mishka_automation/provision.ex            manifest/0 + ensure!/3 through ExtensionProvision
lib/mishka_automation/plugins.ex              the 11 plugin kinds (step types, templates, ...)
lib/mishka_automation/events.ex               every "automation:*" event name and page key
lib/mishka_automation/hooks/                  the hooks (use MishkaInstaller.Event.Hook): page parts,
                                              settings, seed, builder entries
lib/mishka_automation/<area>/__page/          one page's own forms and reads (StepType.Page.*, ...)
lib/mishka_automation_web/routes.ex           @behaviour MishkaCmsCore.ExtensionRouter
lib/mishka_automation_web/sidebar_menu.ex     "sidebar:menus": the link and every page's gate
lib/mishka_automation_web/live/admin/dashboard/<page>/index.ex + index.html.heex
lib/mishka_automation_web/templates/          custom mishka_gervaz templates
lib/mishka_automation/test/                   the test kit: PluginCase, StepTypeCase, Engine, Factory
lib/mishka_automation/dev/                    Generator (Ash.Generator) and Seeds
test/support/                                 test router, endpoint, ConnCase, DataCase, test step
                                              types, test hooks (hooks/), one module per file
```

A **plugin** is a module of one of the 11 kinds (`MishkaAutomation.Plugins`); a **hook** is a
`use MishkaInstaller.Event.Hook` module (`GLOSSARY.md`). Every hook is listed in
`Application.plugins/0`.

## 1. The application: every hook in one list

```elixir
defmodule MishkaAutomation.Application do
  use Application

  # Sets Automation up on a site when an admin asks for it (`installer:extension:install`).
  @provision [MishkaAutomation.Hooks.Installer]
  # The entry in the admin sidebar (`sidebar:menus`).
  @sidebar_menus [MishkaAutomationWeb.SidebarMenu]
  # One group per event, each with a comment naming it.

  @doc "Every mishka_installer plugin this extension ships; one left out never registers."
  @spec plugins() :: [module()]
  def plugins, do: @provision ++ @sidebar_menus

  @impl true
  def start(_type, _args) do
    Supervisor.start_link(plugins(), strategy: :one_for_one, name: MishkaAutomation.Supervisor)
  end
end
```

Rules:

- A hook works only once it is in `plugins/0`.
- Group the hooks by the event they listen on, with one comment per group.
- Oban and its queues belong to the host (`AshOban.config/2` over the host's `:ash_domains`). The
  extension never starts Oban.

## 2. Routes: `MishkaAutomationWeb.Routes`

```elixir
defmodule MishkaAutomationWeb.Routes do
  @behaviour MishkaCmsCore.ExtensionRouter

  @impl true
  def routes(:admin) do
    [
      {:live, "/automation", MishkaAutomationWeb.Live.Admin.Dashboard.Home.Index, :index},
      {:live, "/automation/workflows", MishkaAutomationWeb.Live.Admin.Dashboard.Workflow.Index, :index}
    ]
  end

  def routes(:api), do: []
  def routes(_), do: []
end
```

- **`:admin`:** mounted under `/admin/dashboard` in the host's live session, behind sign-in.
- **`:admin_standalone`:** an admin page without the dashboard frame.
- **`:public`:** site pages, such as a preview.
- **`:api`:** what is not a page, such as an inbound webhook or a JSON endpoint:
  - it goes behind `ExtensionGatePlug`, so a site that switched the extension off answers 404;
  - it has no CSRF check and no session, so a `POST` route checks its own signature;
  - a path that claims an address the host owns fails to compile.

## 3. The sidebar: `MishkaAutomationWeb.SidebarMenu`

```elixir
use MishkaInstaller.Event.Hook, event: "sidebar:menus", initial: %{priority: 50}

@items Enum.map(
         [
           %{extension: :mishka_automation, key: "automation", label: gettext_noop("Automation"),
             icon: "hero-bolt", path: "/admin/dashboard/automation",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Home.Index,
             group: "plugins", order: 30, permissions: @any_area,
             credit_name: "Mishka Automation", credit_url: "https://mishka.tools/cms/extensions/automation"},
           %{extension: :mishka_automation, key: "automation.workflows", label: gettext_noop("Workflows"),
             path: "/admin/dashboard/automation/workflows",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Workflow.Index,
             nav: false, permissions: @workflow}
         ],
         &MishkaCmsCore.Sidebar.Item.new!/1
       )

def permissions(key), do: MishkaCmsCore.Sidebar.permissions(@items, key)

@impl true
def call(%{items: items} = data), do: {:reply, %{data | items: items ++ @items}}
```

- Only the main entry is a link, and it appears under **Plugins**.
- Every other admin page is still declared, with `nav: false`. This is the one place its gate is
  written down.
- Each page reads its own gate from here:

  ```elixir
  on_mount {MishkaCmsCore.LiveUserAuth,
            {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.workflows")}}
  ```

- The main link carries the union of the areas below it.
- Permission names follow `admin:dashboard:automation:<area>`, plus `admin:dashboard:automation:*`
  for the whole extension on the dashboard. For the admin JSON:API they are
  `admin:api:automation:<area>` and `admin:api:automation:*`.

## 4. Install on a site: `Plugins.Installer` + `Provision`

- **The installer plugin.** It subscribes to `installer:extension:install` with
  `extra: [%{label:, summary:, fields: []}]`. That subscription is the whole registration: the
  install wizard and each site's install button find the extension through it.
  - It answers only `%{key: "mishka_automation", ask: :install, site_id:}`, and hands every other
    payload on untouched.
  - It puts its report in `:reports`. It never replies with the report, because every plugin on this
    event sees every call.
  - The actor rides on the payload, and `ExtensionProvision.missing(manifest, actor)` must be empty.
    With no actor, it answers only while the CMS itself is being installed.
- **A site is never set up behind anyone's back.** Automation is installed only when an admin asks
  for it. It never listens for a new site being created.
- **`MishkaAutomation.Provision.manifest/0`.** It returns
  `%{app:, section:, permissions: [{name, description}], …}` plus pages, components and a snippet,
  if Automation ships any.
- **`MishkaAutomation.Provision.ensure!/3`.** It runs through
  `MishkaCmsCore.Runtime.ExtensionProvision`:
  - permission names first, then components, then pages;
  - it writes only what is missing and never updates a row, so a second run changes nothing;
  - it returns a report the admin reads.
- **Today's `rescue`.** The installer's `rescue` stays only because core offers only `ensure!`. It
  logs the error and gives the admin a fixed, translated message.

## 5. An admin page

```elixir
defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Workflow.Index do
  use MishkaCmsCore.ExtensionLiveView   # LiveView, CoreComponents, gettext, path/2, embed_templates

  @impl true
  def mount(_params, _session, socket), do: {:ok, assign(socket, page_title: gettext("Workflows"), url_state: nil)}

  @impl true
  def handle_params(params, uri, socket),
    do: {:noreply, assign(socket, :url_state, MishkaGervaz.Table.Web.UrlSync.decode(params, uri, MishkaAutomation.Workflow))}
end
```

- In `index.html.heex`:
  - the table is `<.live_component module={MishkaGervaz.Table.Web.Live} resource={…}
    current_user={@current_user} url_state={@url_state} />`;
  - the form is `MishkaGervaz.Form.Web.Live` inside `<.modal>`.
- Live updates:
  - a master user subscribes to `"<thing>:<event>"`;
  - a site user subscribes to `"<thing>:<site_id>:<event>"`;
  - the page subscribes only when `connected?/1`.
- Every link goes through `path(@socket, "/admin/dashboard/automation/…")`, and every control has a
  `data-testid`.

## 6. Turning it on in the host (local only, never committed)

- **`config/config.exs`:**
  - `MishkaAutomation` goes in `config :mishka_cms, ash_domains: [...]`;
  - `MishkaAutomationWeb` goes in `config :mishka_cms_core, extensions: [...]`, which is read for
    `<Web>.Routes`.
- **`mix.exs`:** `mishka_dep(:mishka_automation, "~> …")`, so the checkout under `__extensions/` is
  used when it is there.
- **In this repo's `mix.exs`:** `mishka_dep(:mishka_cms_core, …)`, `mishka_dep(:mishka_gervaz, …)`,
  `mishka_dep(:mishka_installer, …)`, with the same `mishka_dep/3` helper the other extensions use.

## 7. Events Automation will likely use (all in use by a shipped extension)

| Event | For |
|---|---|
| `settings:register` | the Automation settings tab |
| `dashboard:widgets` | cards on the CMS dashboard (runs today, waiting decisions) |
| `topbar:search` | finding a page, a workflow or a run |
| `sidebar:status` | what is wrong (failed runs, budget reached) |
| `doctor:checks` | the "check and repair" window |
| `activity:sources` | important events on the Activity page |
| `agent:operations` | the writes an agent receipt can be kept for |

A waiting decision card is on none of these: the core's notifications (`MishkaCmsCore.Notify`) bring it to
the bell of the people who may answer it (`MishkaAutomation.Decisions.Notices`).

## Rules

1. Nothing in core or the host names Automation. Every link, page, setting and card is a plugin, so
   removing the package removes it all.
2. A new page means a route in `Routes`, an item in `SidebarMenu` (`nav: false` if it is not a
   link), and `on_mount` reading its gate from `SidebarMenu.permissions/1`.
3. A new hook goes into its group in `Application.plugins/0`, with a comment naming the event.
4. Install is idempotent and runs only on an admin's request.
5. The host's config lines for Automation stay local; only the extension's own files are committed.
6. The test host in `test/support/` mirrors the CMS router and pipelines, so tests exercise real
   tenancy and permissions.
