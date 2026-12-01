# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SidebarMenu do
  @moduledoc """
  Mishka Automation's admin pages and the one sidebar entry that links to them: a `"sidebar:menus"`
  plugin (`MishkaCmsCore.Sidebar`).

  `automation` is a link in the core's **Plugins** section, and the pages a person goes to on
  purpose are entries under it (#75): Workflows (`automation.workflows`), gated by the workflow
  area. The core never names
  this extension, so removing it removes the entry and nothing in `MishkaCmsCore.Sidebar` changes.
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

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Sidebar
  alias MishkaCmsCore.Sidebar.Item

  @any_area [{:under, "admin:dashboard:automation"}]
  @workflow_area ["admin:dashboard:automation:workflow"]

  @items Sidebar.items!([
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
             credit_url: "https://mishka.tools/cms/extensions/automation"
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
           }
         ])

  @doc "This extension's sidebar entry plus every admin page it owns."
  @spec items() :: [Item.t()]
  def items, do: @items

  @doc "The permissions declared for one of this extension's pages. See `MishkaCmsCore.Sidebar.permissions/2`."
  @spec permissions(String.t()) :: [AccessPermissions.requirement()]
  def permissions(key), do: Sidebar.permissions(@items, key)

  @impl true
  def call(%{items: items} = data), do: {:reply, %{data | items: items ++ @items}}
end
