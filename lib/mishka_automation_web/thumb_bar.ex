# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ThumbBar do
  @moduledoc """
  The bar for the thumb at the bottom of every Automation page on a phone (board "Mobile", "A bar
  for the thumb"): Overview, Workflows, Decisions with the number of cards waiting, and More, which
  opens a sheet with the other Automation pages the reader may open.

  The tab of a page is read from `MishkaAutomationWeb.SidebarMenu`: the entry of the page's
  LiveView, its `mark` or its parents up to Overview, Workflows or Decisions; any other page marks
  More. The count is the sidebar's (`MishkaCmsCore.Sidebar.Counts`, in memory) and the pages of
  More are the sidebar's entries the reader sees (`MishkaCmsCore.Sidebar.visible_to?/2`), so the bar
  costs no query once the reader's permissions are loaded. The sheet opens and shuts in the
  browser (`Phoenix.LiveView.JS`). Wider than 640px the bar is not drawn.

  `MishkaAutomationWeb.Components.design_styles/1` draws it when it is given the page and the
  reader, so every Automation page has it; its style sheet adds 66px to the foot of `main` while the
  bar is on the page, so the last rows are never under it.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.{Components, SidebarMenu}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Sidebar
  alias MishkaCmsCore.Sidebar.Counts
  alias Phoenix.LiveView.JS

  @tabs ["automation.overview", "automation.workflows", "automation.decisions"]
  @sheet "automation-more-sheet"

  @doc "The bar for `user` on the page `page` (its LiveView module)."
  attr(:page, :atom, default: nil)
  attr(:user, :any, required: true)

  def thumb_bar(assigns) do
    user = AccessPermissions.with_permissions(assigns.user)
    site_id = Map.get(user, :site_id)
    items = Enum.filter(SidebarMenu.items(), &Sidebar.visible_to?(&1, user))
    keys = MapSet.new(items, & &1.key)

    assigns =
      assign(assigns,
        tab: tab(assigns.page),
        tabs: Enum.filter(tabs(), &MapSet.member?(keys, &1.key)),
        more: Enum.filter(items, &more?/1),
        waiting: waiting(site_id),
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
          {@waiting}
        </span>
      </.link>
      <button
        type="button"
        phx-click={JS.show(to: "##{@sheet}", display: "block")}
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
    <div id={@sheet} class="fixed inset-0 z-[80] hidden" data-testid="automation-more">
      <button
        type="button"
        phx-click={JS.hide(to: "##{@sheet}")}
        aria-label={gettext("Close")}
        class="absolute inset-0 h-full w-full cursor-default border-0 bg-[rgba(23,22,26,0.42)]"
      ></button>
      <div
        role="dialog"
        aria-modal="true"
        aria-label={gettext("More of Automation")}
        phx-window-keydown={JS.hide(to: "##{@sheet}")}
        phx-key="Escape"
        class="mk-in absolute inset-x-0 bottom-0 max-h-[85vh] overflow-y-auto rounded-t-[24px] bg-white px-[18px] pt-2.5 pb-[max(22px,env(safe-area-inset-bottom))]"
      >
        <div class="mx-auto h-[5px] w-11 rounded-[3px] bg-[#dcdad3]"></div>
        <div class={[
          "mt-4 text-[19px] font-semibold text-[#17161a]",
          Components.space_font()
        ]}>
          {gettext("Automation")}
        </div>
        <div class="mt-3 grid grid-cols-2 gap-2">
          <.link
            :for={item <- @more}
            navigate={item.path}
            class="flex min-h-[64px] flex-col justify-center gap-1 rounded-[14px] border border-[#ecebe6] bg-[#faf9f6] px-3.5 text-[13px] font-bold text-[#17161a] no-underline"
            data-testid="thumb-more-page"
          >
            {Gettext.gettext(MishkaCmsCore.Gettext, item.label)}
          </.link>
        </div>
      </div>
    </div>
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

  defp more?(%{nav: false}), do: false
  defp more?(%{key: key}) when key in @tabs, do: false

  defp more?(%{parent: parent}) when is_binary(parent),
    do: String.starts_with?(parent, "automation")

  defp more?(_item), do: false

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

  defp waiting(site_id) do
    case Counts.for_viewer(site_id) do
      %{"automation.decisions" => {count, _tone}} when is_integer(count) -> count
      _none -> 0
    end
  end
end
