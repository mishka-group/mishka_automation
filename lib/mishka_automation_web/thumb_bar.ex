# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ThumbBar do
  @moduledoc """
  The bar for the thumb at the bottom of every Automation page on a phone (board "Mobile", "A bar
  for the thumb"): Overview, Workflows, Decisions with the number of cards waiting, and More, which
  opens the sheet of every Automation page the reader may open, the same sheet the section's name
  opens in the phone's top bar (the core's `#admin-section-sheet`, drawn because the Automation
  entry sets `phone_menu`, `MishkaCmsCore.Sidebar.section_menu/2`).

  The tab of a page is read from `MishkaAutomationWeb.SidebarMenu`: the entry of the page's
  LiveView, its `mark` or its parents up to Overview, Workflows or Decisions; any other page marks
  More. The count is the sidebar's: the page's `@sidebar_counts` when it is given (`counts`), which
  the core's `MishkaCmsCore.Layouts.Nav` keeps live on every admin page, so the number moves the
  moment a card opens or is answered; else read once from `MishkaCmsCore.Sidebar.Counts` (in
  memory). It is every card of the site, so only who reads them all is shown it
  (`MishkaAutomationWeb.SidebarMenu.counts?/2`). The tabs are the
  sidebar's entries the reader sees (`MishkaCmsCore.Sidebar.visible_to?/2`), so the bar costs no
  query once the reader's permissions are loaded. The sheet opens in the browser
  (`Phoenix.LiveView.JS`). Wider than 640px the bar is not drawn.

  `MishkaAutomationWeb.Components.design_styles/1` draws it when it is given the page and the
  reader, so every Automation page has it; its style sheet adds 66px to the foot of `main` while the
  bar is on the page, so the last rows are never under it.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.{Components, SidebarMenu}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Sidebar
  alias MishkaCmsCore.Sidebar.Counts
  alias Phoenix.LiveView.JS

  @decisions "automation.decisions"
  @tabs ["automation.overview", "automation.workflows", @decisions]
  @sheet "admin-section-sheet"

  @doc "The bar for `user` on the page `page` (its LiveView module)."
  attr(:page, :atom, default: nil)
  attr(:user, :any, required: true)
  attr(:counts, :map, default: nil, doc: "the page's `@sidebar_counts`, kept live by the core")

  def thumb_bar(assigns) do
    user = AccessPermissions.with_permissions(assigns.user)
    site_id = Map.get(user, :site_id)
    items = Enum.filter(SidebarMenu.items(), &Sidebar.visible_to?(&1, user))
    keys = MapSet.new(items, & &1.key)

    assigns =
      assign(assigns,
        tab: tab(assigns.page),
        tabs: Enum.filter(tabs(), &MapSet.member?(keys, &1.key)),
        waiting: waiting(user, assigns.counts || Counts.for_viewer(site_id)),
        sheet: @sheet
      )

    ~H"""
    <nav
      aria-label={gettext("Automation")}
      class="fixed inset-x-0 bottom-0 z-[45] hidden h-[66px] border-t border-[#ecebe6] bg-white px-2 pt-[7px] pb-[max(10px,env(safe-area-inset-bottom))] max-[640px]:flex"
      data-testid="automation-thumb-bar"
    >
      <.link
        :for={item <- @tabs}
        navigate={item.path}
        aria-current={if(@tab == item.key, do: "page")}
        class={[
          "relative flex h-[49px] flex-1 flex-col items-center justify-center gap-[3px] rounded-xl text-[10.5px] font-bold no-underline",
          (@tab == item.key && "bg-[#f2f1fc] text-[#4f4bcc]") || "text-[#6f6d68]"
        ]}
        data-testid={"thumb-#{item.tab}"}
      >
        <Components.glyph name={item.icon} size={19} />
        {item.label}
        <span
          :if={item.key == "automation.decisions" and @waiting > 0}
          class="absolute top-0.5 left-[calc(50%+6px)] flex h-4 min-w-4 items-center justify-center rounded-lg bg-[#e0a23a] px-1 text-[9.5px] font-extrabold text-white"
          data-testid="thumb-decisions-count"
        >
          {Localized.number(@waiting)}
        </span>
      </.link>
      <button
        type="button"
        phx-click={JS.show(to: "##{@sheet}")}
        aria-haspopup="dialog"
        aria-controls={@sheet}
        class={[
          "relative flex h-[49px] flex-1 cursor-pointer flex-col items-center justify-center gap-[3px] rounded-xl border-0 text-[10.5px] font-bold",
          (@tab == :more && "bg-[#f2f1fc] text-[#4f4bcc]") || "bg-transparent text-[#6f6d68]"
        ]}
        data-testid="thumb-more"
      >
        <Components.glyph name="grid" size={19} />
        {gettext("More")}
      </button>
    </nav>
    """
  end

  defp tabs do
    [
      %{key: "automation.overview", tab: "overview", icon: "home", label: gettext("Overview")},
      %{key: "automation.workflows", tab: "workflows", icon: "flow", label: gettext("Workflows")},
      %{key: "automation.decisions", tab: "decisions", icon: "inbox", label: gettext("Decisions")}
    ]
    |> Enum.map(fn tab -> Map.put(tab, :path, path(tab.key)) end)
  end

  defp path(key), do: Enum.find_value(SidebarMenu.items(), &(&1.key == key && &1.path))

  @doc "The tab the page `page` (a LiveView module) marks: an entry key of the bar, or `:more`."
  @spec tab(module() | nil) :: String.t() | :more
  def tab(page) do
    items = SidebarMenu.items()

    items
    |> Enum.filter(&(&1.module == page and &1.key != "automation"))
    |> Enum.find_value(:more, &climb(&1, items))
  end

  defp climb(%{key: key}, _items) when key in @tabs, do: key
  defp climb(%{mark: mark}, items) when is_binary(mark), do: climb_key(mark, items)
  defp climb(%{parent: parent}, items) when is_binary(parent), do: climb_key(parent, items)
  defp climb(_item, _items), do: nil

  defp climb_key(key, _items) when key in @tabs, do: key

  defp climb_key(key, items) do
    case Enum.find(items, &(&1.key == key)) do
      nil -> nil
      item -> climb(item, items)
    end
  end

  defp waiting(user, %{@decisions => {count, _tone}}) when is_integer(count),
    do: if(SidebarMenu.counts?(user, @decisions), do: count, else: 0)

  defp waiting(_user, _none), do: 0
end
