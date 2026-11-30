# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SidebarMenu do
  @moduledoc """
  Mishka Automation's admin pages and the one sidebar entry that links to them: a `"sidebar:menus"`
  plugin (`MishkaCmsCore.Sidebar`).

  Only `automation` is a link; it lands in the core's **Plugins** section. The core never names
  this extension, so removing it removes the entry and nothing in `MishkaCmsCore.Sidebar` changes.
  Every other admin page is declared here too, with `nav: false`, because this is where its gate is
  written down. A page reads its own gate from here:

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

  @items Enum.map(
           [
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
             }
           ],
           &Item.new!/1
         )

  @doc "This extension's sidebar entry plus every admin page it owns."
  @spec items() :: [Item.t()]
  def items, do: @items

  @doc "The permissions declared for one of this extension's pages. See `MishkaCmsCore.Sidebar.permissions/2`."
  @spec permissions(String.t()) :: [AccessPermissions.requirement()]
  def permissions(key), do: Sidebar.permissions(@items, key)

  @impl true
  def call(%{items: items} = data), do: {:reply, %{data | items: items ++ @items}}
end
