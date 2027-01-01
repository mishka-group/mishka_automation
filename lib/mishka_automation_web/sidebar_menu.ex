# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SidebarMenu do
  @moduledoc """
  Mishka Automation's admin pages and the one sidebar entry that links to them: a `"sidebar:menus"`
  plugin (`MishkaCmsCore.Sidebar`).

  `automation` is a link in the core's **Plugins** section, and the pages a person goes to on
  purpose are the entries under it, the menu of the design's boards (#75) and Projects. A test holds
  the whole tree against it (`admin_home_test.exs`):

    * **Overview** (the entry's own page; declared before the entry, so the sidebar marks it on that
      page), with the **Control room** under it;
    * **Workflows**, with the number of those not archived
      (`MishkaAutomation.Resources.Notifiers.CountWorkflows`), and **Runs** and **Templates** under it;
    * **Decisions**, with the number of cards waiting (`MishkaCmsCore.Sidebar.Counts`);
    * **Bots**, with their number (`MishkaAutomation.Resources.Notifiers.CountBots`);
    * **Library**, with the **MCP hub** and **Knowledge** under it;
    * **Autonomy levels** (the boards' "Trust and budgets"), with **Checks and learning** and
      **Evals** under it (`MishkaAutomation.Settings.Features` takes either out);
    * **Coding agents**;
    * **People**, with **Projects** under it, which the boards open from People's head alone;
    * **Settings**, last.

  A number is the whole site's, so only who reads all it counts is shown it (`counts?/2`): a master and
  who holds all of Automation, for Bots whoever reads the bots. The page of anybody else lists what they
  may read, and their entry has no number.

  Each is gated by its own area and most by the workflow area too. A person who may open an entry and
  not the one above it finds it in that one's place, where the core's sidebar moves it up.

  The page of one thing (a workflow, a run, a bot, an eval suite, a connection) is `nav: false` and
  keeps the entry it opens from marked. The core never names this extension, so removing it removes
  the entry and nothing in `MishkaCmsCore.Sidebar` changes.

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
  alias MishkaAutomationWeb.Design.Icons
  alias MishkaCmsCore.Accounts.AdminSite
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

  # Who reads the number of an entry: it is the whole site's, so only who reads all of what it counts,
  # as the policies of `MishkaAutomation.Workflow`, `Wait` and `Bot` say. A master always does.
  @count_permissions %{
    "automation.workflows" => ["admin:dashboard:automation:*"],
    "automation.decisions" => ["admin:dashboard:automation:*"],
    "automation.bots" => @bots_area
  }

  # The design's own icon of an entry a phone shows one for, and of Automation itself (`icon_path`).
  # `icon` is the nearest heroicon.
  @glyphs %{
    "automation" => "flow",
    "automation.overview" => "grid",
    "automation.control_room" => "route",
    "automation.workflows" => "flow",
    "automation.runs" => "play",
    "automation.templates" => "grid",
    "automation.decisions" => "checkc",
    "automation.bots" => "bot",
    "automation.library" => "book",
    "automation.hub" => "server",
    "automation.knowledge" => "data",
    "automation.trust" => "shield",
    "automation.checks" => "checkc",
    "automation.evals" => "beaker",
    "automation.agents" => "code",
    "automation.people" => "users",
    "automation.projects" => "folder",
    "automation.settings" => "cog"
  }

  drawn = fn entry ->
    case @glyphs[entry.key] do
      nil -> entry
      name -> Map.put(entry, :icon_path, Icons.path(name))
    end
  end

  entries = [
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
      key: "automation.workflows.builder",
      label: gettext_noop("Workflow builder"),
      icon: "hero-squares-2x2",
      path: "/admin/dashboard/automation/workflows",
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
      key: "automation.hub.site_server",
      label: gettext_noop("Inside server"),
      icon: "hero-server",
      path: "/admin/dashboard/automation/hub",
      module: MishkaAutomationWeb.Live.Admin.Dashboard.Hub.SiteServer,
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
      parent: "automation.trust",
      order: 10,
      permissions: @checks_area ++ @workflow_area
    },
    %{
      extension: :mishka_automation,
      key: "automation.evals",
      label: gettext_noop("Evals"),
      icon: "hero-beaker",
      path: "/admin/dashboard/automation/evals",
      module: MishkaAutomationWeb.Live.Admin.Dashboard.Evals.Index,
      parent: "automation.trust",
      order: 20,
      permissions: @evals_area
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
      key: "automation.agents",
      label: gettext_noop("Coding agents"),
      icon: "hero-code-bracket",
      path: "/admin/dashboard/automation/agents",
      module: MishkaAutomationWeb.Live.Admin.Dashboard.Agents.Index,
      parent: "automation",
      order: 50,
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
      key: "automation.projects",
      label: gettext_noop("Projects"),
      icon: "hero-folder",
      path: "/admin/dashboard/automation/projects",
      module: MishkaAutomationWeb.Live.Admin.Dashboard.Projects.Index,
      parent: "automation.people",
      order: 10,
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
    }
  ]

  counted = fn %{key: key} = entry ->
    case @count_permissions do
      %{^key => permissions} -> Map.put(entry, :count_permissions, permissions)
      _no_number -> entry
    end
  end

  @items entries |> Enum.map(&(&1 |> drawn.() |> counted.())) |> Sidebar.items!()

  @doc "This extension's sidebar entry plus every admin page it owns; one switched off is not in the menu."
  @spec items() :: [Item.t()]
  def items, do: Enum.map(@items, &switched/1)

  defp switched(%{key: "automation.evals"} = item), do: %{item | nav: Features.on?(:evals)}
  defp switched(%{key: "automation.checks"} = item), do: %{item | nav: Features.on?(:checks)}
  defp switched(item), do: item

  @doc "The permissions declared for one of this extension's pages. See `MishkaCmsCore.Sidebar.permissions/2`."
  @spec permissions(String.t()) :: [AccessPermissions.requirement()]
  def permissions(key), do: Sidebar.permissions(@items, key)

  @doc "Whether `user` may open the page `key`, by what that page's own gate asks."
  @spec opens?(map() | nil, String.t()) :: boolean()
  def opens?(user, key), do: AccessPermissions.match?(user, %{}, permissions: permissions(key))

  @doc """
  The entry `key` as a part of the path above a page's title: its label, and its address when
  `user` may open it.
  """
  @spec crumb(map() | nil, String.t()) :: %{
          required(:label) => String.t(),
          optional(:navigate) => String.t()
        }
  def crumb(user, key) do
    item = Enum.find(@items, &(&1.key == key))
    crumb = %{label: Gettext.gettext(MishkaCmsCore.Gettext, item.label)}
    if opens?(user, key), do: Map.put(crumb, :navigate, item.path), else: crumb
  end

  @doc """
  Whether `user` reads the number beside the entry `key`: a master, or who holds one of its
  `count_permissions`. Everybody else sees the entry with no number, since the number is the whole
  site's and the page lists them fewer.
  """
  @spec counts?(map() | nil, String.t()) :: boolean()
  def counts?(user, key),
    do:
      AdminSite.master?(user) or
        AccessPermissions.match?(user, %{}, permissions: Map.fetch!(@count_permissions, key))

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
