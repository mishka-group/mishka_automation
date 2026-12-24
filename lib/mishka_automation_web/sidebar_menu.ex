# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SidebarMenu do
  @moduledoc """
  Mishka Automation's admin pages and the one sidebar entry that links to them: a `"sidebar:menus"`
  plugin (`MishkaCmsCore.Sidebar`).

  `automation` is a link in the core's **Plugins** section, and the pages a person goes to on
  purpose are entries under it (#75): the Overview first (`automation.overview`, the entry's own
  page; it is declared before the entry so the sidebar marks it on that page) with the Control
  room under it (`automation.control_room`, gated by the run area), Workflows
  (`automation.workflows`, with the number of the site's workflows that are not archived,
  `MishkaAutomation.Resources.Notifiers.CountWorkflows`) with Runs and Templates under it, Decisions (with the number of cards waiting, `MishkaCmsCore.Sidebar.Counts`), Bots (with the number of bots, `MishkaAutomation.Resources.Notifiers.CountBots`; gated by the bots area or the channels area; One bot, One team, One chat platform and Connect keep it marked), Coding agents (gated by the agents area; One task and One machine keep it marked), Trust
  and budgets, Evals (`MishkaAutomation.Settings.Features`, `:evals`, takes it out; Checks and learning keeps it marked, with no line of its own until its last section is built), People, Projects and Settings, last. The MCP hub (`automation.hub`, gated by the hub
  area) sits under the Library, and the list of its clients (`automation.hub.clients`) and One client of the hub (`automation.hub.client`) keep it marked. Each is gated by its own area and, but for Settings,
  the workflow area too; One workflow, One run, One step type and One person are `nav: false` pages that
  keep Workflows, Runs, Workflows and People marked, and a Connection, a Model provider and a Plugin keep
  Settings marked. The core never names this extension, so removing it removes the entry and
  nothing in `MishkaCmsCore.Sidebar` changes.
  Every other admin page is declared here too, with `nav: false`, because this is where its gate is
  written down. The workflow builder (`automation.workflows.builder`) is mishka_cms_builder's page,
  gated by that page and by the kind's own permissions (`MishkaAutomationWeb.Builder.WorkflowKind`),
  which are the ones declared here; it names no module, so it never gates the builder's other
  editors, and Workflows stays marked while it is open (#75). A page reads its own gate from here:

      on_mount {MishkaCmsCore.LiveUserAuth,
                {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation")}}

  Registered in `MishkaAutomation.Application`.
  """

  use MishkaInstaller.Event.Hook, event: "sidebar:menus", initial: %{priority: 50}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Settings.Features
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Sidebar
  alias MishkaCmsCore.Sidebar.Item

  @any_area [{:under, "admin:dashboard:automation"}]
  @workflow_area ["admin:dashboard:automation:workflow"]
  @run_area ["admin:dashboard:automation:run" | @workflow_area]
  @decision_area ["admin:dashboard:automation:decision" | @workflow_area]
  @template_area ["admin:dashboard:automation:template" | @workflow_area]
  @library_area ["admin:dashboard:automation:library" | @workflow_area]
  @settings_area ["admin:dashboard:automation:settings"]
  @project_area ["admin:dashboard:automation:project"]
  @people_area ["admin:dashboard:automation:project" | @workflow_area]
  @hub_area ["admin:dashboard:automation:hub", {:under, "admin:dashboard:automation:hub"}]
  @knowledge_area [
    "admin:dashboard:automation:knowledge",
    {:under, "admin:dashboard:automation:knowledge"}
  ]
  @bots_area ["admin:dashboard:automation:bots", {:under, "admin:dashboard:automation:bots"}]
  @channels_area [
    "admin:dashboard:automation:channels",
    {:under, "admin:dashboard:automation:channels"}
  ]
  @channels_write ["admin:dashboard:automation:channels:write"]
  @agents_area [
    "admin:dashboard:automation:agents",
    {:under, "admin:dashboard:automation:agents"}
  ]
  @evals_area [
    "admin:dashboard:automation:evals",
    {:under, "admin:dashboard:automation:evals"}
  ]

  @checks_area [
    "admin:dashboard:automation:checks",
    {:under, "admin:dashboard:automation:checks"}
  ]

  @items Sidebar.items!([
           %{
             extension: :mishka_automation,
             key: "automation.overview",
             label: gettext_noop("Overview"),
             icon: "hero-home",
             path: "/admin/dashboard/automation",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Home.Index,
             parent: "automation",
             order: 10,
             permissions: @any_area
           },
           %{
             extension: :mishka_automation,
             key: "automation",
             label: gettext_noop("Automation"),
             icon: "hero-bolt",
             path: "/admin/dashboard/automation",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Home.Index,
             group: "plugins",
             order: 30,
             permissions: @any_area,
             credit_name: "Mishka Automation",
             credit_url: "https://mishka.tools/cms/extensions/automation",
             phone_menu: true
           },
           %{
             extension: :mishka_automation,
             key: "automation.control_room",
             label: gettext_noop("Control room"),
             icon: "hero-map",
             path: "/admin/dashboard/automation/control",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Control.Index,
             parent: "automation.overview",
             order: 10,
             permissions: @run_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.workflows",
             label: gettext_noop("Workflows"),
             icon: "hero-squares-2x2",
             path: "/admin/dashboard/automation/workflows",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Workflows.Index,
             parent: "automation",
             order: 20,
             count_label: gettext_noop("Workflows that are not archived"),
             permissions: @workflow_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.workflows.show",
             label: gettext_noop("Workflow"),
             icon: "hero-squares-2x2",
             path: "/admin/dashboard/automation/workflows",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Workflows.Show,
             nav: false,
             mark: "automation.workflows",
             permissions: @workflow_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.runs",
             label: gettext_noop("Runs"),
             icon: "hero-play",
             path: "/admin/dashboard/automation/runs",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Runs.Index,
             parent: "automation.workflows",
             order: 10,
             permissions: @run_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.runs.show",
             label: gettext_noop("Run"),
             icon: "hero-play",
             path: "/admin/dashboard/automation/runs",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Runs.Show,
             nav: false,
             mark: "automation.runs",
             permissions: @run_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.templates",
             label: gettext_noop("Templates"),
             icon: "hero-document-duplicate",
             path: "/admin/dashboard/automation/templates",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Templates.Index,
             parent: "automation.workflows",
             order: 20,
             permissions: @template_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.decisions",
             label: gettext_noop("Decisions"),
             icon: "hero-inbox",
             path: "/admin/dashboard/automation/decisions",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Decisions.Index,
             parent: "automation",
             order: 30,
             count_label: gettext_noop("Cards waiting for a person"),
             permissions: @decision_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.bots",
             label: gettext_noop("Bots"),
             icon: "hero-chat-bubble-left-right",
             path: "/admin/dashboard/automation/bots",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Bots.Index,
             parent: "automation",
             order: 32,
             count_label: gettext_noop("Bots that are not archived"),
             permissions: @bots_area ++ @channels_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.bot",
             label: gettext_noop("One bot"),
             icon: "hero-chat-bubble-left-right",
             path: "/admin/dashboard/automation/bots",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Bots.Show,
             nav: false,
             mark: "automation.bots",
             permissions: @bots_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.team",
             label: gettext_noop("One team of bots"),
             icon: "hero-user-group",
             path: "/admin/dashboard/automation/bots",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Bots.Team,
             nav: false,
             mark: "automation.bots",
             permissions: @bots_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.channel",
             label: gettext_noop("One chat platform"),
             icon: "hero-hashtag",
             path: "/admin/dashboard/automation/bots",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Channels.Show,
             nav: false,
             mark: "automation.bots",
             permissions: @channels_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.channel.connect",
             label: gettext_noop("Connect a chat platform"),
             icon: "hero-link",
             path: "/admin/dashboard/automation/bots",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Channels.Connect,
             nav: false,
             mark: "automation.bots",
             permissions: @channels_write
           },
           %{
             extension: :mishka_automation,
             key: "automation.agents",
             label: gettext_noop("Coding agents"),
             icon: "hero-code-bracket",
             path: "/admin/dashboard/automation/agents",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Agents.Index,
             parent: "automation",
             order: 33,
             permissions: @agents_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.agents.job",
             label: gettext_noop("One task of a coding agent"),
             icon: "hero-code-bracket",
             path: "/admin/dashboard/automation/agents",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Agents.Job,
             nav: false,
             mark: "automation.agents",
             permissions: @agents_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.agents.machine",
             label: gettext_noop("One machine"),
             icon: "hero-computer-desktop",
             path: "/admin/dashboard/automation/agents",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Agents.Machine,
             nav: false,
             mark: "automation.agents",
             permissions: @agents_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.channel.practice",
             label: gettext_noop("The practice chat"),
             icon: "hero-chat-bubble-left-right",
             path: "/admin/dashboard/automation/bots",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Channels.Practice,
             nav: false,
             mark: "automation.bots",
             permissions: @channels_write
           },
           %{
             extension: :mishka_automation,
             key: "automation.library",
             label: gettext_noop("Library"),
             icon: "hero-squares-2x2",
             path: "/admin/dashboard/automation/library",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Library.Index,
             parent: "automation",
             order: 35,
             permissions: @library_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.hub",
             label: gettext_noop("MCP hub"),
             icon: "hero-server-stack",
             path: "/admin/dashboard/automation/hub",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Index,
             parent: "automation.library",
             order: 10,
             permissions: @hub_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.knowledge",
             label: gettext_noop("Knowledge"),
             icon: "hero-book-open",
             path: "/admin/dashboard/automation/knowledge",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Knowledge.Index,
             parent: "automation.library",
             order: 20,
             permissions: @knowledge_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.knowledge.note",
             label: gettext_noop("Note"),
             icon: "hero-document-text",
             path: "/admin/dashboard/automation/knowledge",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Knowledge.Note,
             nav: false,
             mark: "automation.knowledge",
             permissions: @knowledge_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.eval_suite",
             label: gettext_noop("Eval suite"),
             icon: "hero-check-badge",
             path: "/admin/dashboard/automation/evals",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Evals.Suite,
             nav: false,
             mark: "automation.evals",
             permissions: @evals_area ++ @knowledge_area ++ @workflow_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.hub.clients",
             label: gettext_noop("Hub clients"),
             icon: "hero-key",
             path: "/admin/dashboard/automation/hub",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Clients,
             nav: false,
             mark: "automation.hub",
             permissions: @hub_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.hub.client",
             label: gettext_noop("Hub client"),
             icon: "hero-key",
             path: "/admin/dashboard/automation/hub",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Client,
             nav: false,
             mark: "automation.hub",
             permissions: @hub_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.hub.server",
             label: gettext_noop("Outside server"),
             icon: "hero-server",
             path: "/admin/dashboard/automation/hub",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Server,
             nav: false,
             mark: "automation.hub",
             permissions: @hub_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.hub.mcp",
             label: gettext_noop("MCP"),
             icon: "hero-squares-2x2",
             path: "/admin/dashboard/automation/hub",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Mcp,
             nav: false,
             mark: "automation.hub",
             permissions: @hub_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.trust",
             label: gettext_noop("Autonomy levels"),
             icon: "hero-shield-check",
             path: "/admin/dashboard/automation/trust",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Trust.Index,
             parent: "automation",
             order: 40,
             permissions: @workflow_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.checks",
             label: gettext_noop("Checks and learning"),
             icon: "hero-academic-cap",
             path: "/admin/dashboard/automation/checks",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Checks.Index,
             nav: false,
             mark: "automation.evals",
             permissions: @checks_area ++ @workflow_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.evals",
             label: gettext_noop("Evals"),
             icon: "hero-beaker",
             path: "/admin/dashboard/automation/evals",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Evals.Index,
             parent: "automation",
             order: 45,
             permissions: @evals_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.people",
             label: gettext_noop("People"),
             icon: "hero-users",
             path: "/admin/dashboard/automation/people",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.People.Index,
             parent: "automation",
             order: 70,
             permissions: @people_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.people.person",
             label: gettext_noop("Person"),
             icon: "hero-user",
             path: "/admin/dashboard/automation/people",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.People.Show,
             nav: false,
             mark: "automation.people",
             permissions: @people_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.library.step",
             label: gettext_noop("Step type"),
             icon: "hero-squares-2x2",
             path: "/admin/dashboard/automation/library/steps",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Library.StepType,
             nav: false,
             mark: "automation.library",
             permissions: @library_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.library.tool",
             label: gettext_noop("Tool"),
             icon: "hero-wrench",
             path: "/admin/dashboard/automation/library/tools",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Library.Tool,
             nav: false,
             mark: "automation.library",
             permissions: @library_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.library.skill",
             label: gettext_noop("Skill"),
             icon: "hero-book-open",
             path: "/admin/dashboard/automation/library/skills",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Library.Skill,
             nav: false,
             mark: "automation.library",
             permissions: @library_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.projects",
             label: gettext_noop("Projects"),
             icon: "hero-folder",
             path: "/admin/dashboard/automation/projects",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Projects.Index,
             parent: "automation",
             order: 80,
             permissions: @project_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.settings",
             label: gettext_noop("Settings"),
             icon: "hero-cog-6-tooth",
             path: "/admin/dashboard/automation/settings",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Index,
             parent: "automation",
             order: 90,
             permissions: @settings_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.settings.connection",
             label: gettext_noop("Connection"),
             icon: "hero-key",
             path: "/admin/dashboard/automation/settings/connections",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Connection,
             nav: false,
             mark: "automation.settings",
             permissions: @settings_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.settings.provider",
             label: gettext_noop("Model provider"),
             icon: "hero-sparkles",
             path: "/admin/dashboard/automation/settings/providers",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Provider,
             nav: false,
             mark: "automation.settings",
             permissions: @settings_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.settings.plugin",
             label: gettext_noop("Plugin"),
             icon: "hero-puzzle-piece",
             path: "/admin/dashboard/automation/settings/plugins",
             module: MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Plugin,
             nav: false,
             mark: "automation.settings",
             permissions: @settings_area
           },
           %{
             extension: :mishka_automation,
             key: "automation.workflows.builder",
             label: gettext_noop("Workflow builder"),
             icon: "hero-squares-2x2",
             path: "/admin/dashboard/automation/workflows",
             nav: false,
             mark: "automation.workflows",
             permissions: @workflow_area
           }
         ])

  @doc "This extension's sidebar entry plus every admin page it owns; one switched off is not in the menu."
  @spec items() :: [Item.t()]
  def items do
    case Features.on?(:evals) do
      true -> @items
      false -> Enum.map(@items, &off/1)
    end
  end

  defp off(%{key: "automation.evals"} = item), do: %{item | nav: false}
  defp off(item), do: item

  @doc "The permissions declared for one of this extension's pages. See `MishkaCmsCore.Sidebar.permissions/2`."
  @spec permissions(String.t()) :: [AccessPermissions.requirement()]
  def permissions(key), do: Sidebar.permissions(@items, key)

  @doc "Whether `user` may open the page `key`, by what that page's own gate asks."
  @spec opens?(map() | nil, String.t()) :: boolean()
  def opens?(user, key), do: AccessPermissions.match?(user, %{}, permissions: permissions(key))

  @doc "The entries of the menu under Automation that `user` may open, the Overview aside, in its order."
  @spec opened(map() | nil) :: [Item.t()]
  def opened(user) do
    Enum.filter(items(), fn item ->
      item.nav and item.key not in ["automation", "automation.overview"] and
        AccessPermissions.match?(user, %{}, permissions: item.permissions)
    end)
  end

  @impl true
  def call(%{items: items} = data), do: {:reply, %{data | items: items ++ items()}}
end
