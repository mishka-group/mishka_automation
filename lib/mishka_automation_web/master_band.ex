# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.MasterBand do
  @moduledoc """
  The dark "Master view" band under the admin top bar while a master looks at All sites (#75): how
  many sites, how many workflows they have together, and a button for each of the first
  three sites with its own number, which opens that site. With more sites a last button opens the
  core's site switcher, where the others are searched and paged.

  A button presses the switcher's own row (its `"pick"` event), so the pick is kept, told to the
  master's other pages and followed exactly as from the switcher.

  The numbers are the ones beside "Workflows" in the menu
  (`MishkaAutomation.Resources.Notifiers.CountWorkflows.shown/1`), read from memory: the band asks
  the database nothing. They are left out for a master who may not open Workflows, and until the
  first count of a node that just started. The band is drawn again when the core hands it new
  `@sidebar_counts` (`counts`).

  `MishkaAutomation.Hooks.TopbarBands` puts it on every Automation page.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Notifiers.CountWorkflows
  alias MishkaAutomationWeb.{Components, SidebarMenu}
  alias MishkaCmsCore.Layouts.SiteSwitcher
  alias MishkaCmsCore.Localized
  alias Phoenix.LiveView.JS

  @shown 3
  # The core draws the switcher of every admin page under this id (`MishkaCmsCore.Layouts.topbar/1`).
  @switcher "admin-site-switcher"

  @doc "The band of a master on All sites, with what `MishkaCmsCore.Layouts.TopbarBands` hands a band; nothing with one site."
  @spec render(map()) :: Phoenix.LiveView.Rendered.t()
  def render(%{current_user: user}) do
    %{sites: sites, total: total} = SiteSwitcher.page("", nil, 0, @shown)

    draw(%{
      sites: sites,
      total: total,
      more: total - length(sites),
      counted: SidebarMenu.opens?(user, "automation.workflows") && counted(sites),
      switcher: @switcher
    })
  end

  defp counted(sites), do: sites |> Enum.map(& &1.id) |> CountWorkflows.shown()

  defp draw(%{total: total} = assigns) when total < 2, do: ~H""

  defp draw(assigns) do
    ~H"""
    <Components.dark_block
      class="flex flex-wrap items-center gap-2.5 px-8 py-[9px] text-[12.5px] font-semibold text-white max-[980px]:px-[15px]"
      data-testid="master-band"
    >
      <span class="rounded-[20px] bg-[#6d69e6] px-[9px] py-0.5 text-[9.5px] font-extrabold tracking-[0.04em]">
        {gettext("MASTER VIEW")}
      </span>
      <span data-testid="master-band-text">{text(@total, @counted)}</span>
      <span class="flex-auto max-[640px]:hidden"></span>
      <button
        :for={site <- @sites}
        type="button"
        phx-click={JS.push("pick", value: %{site: site.id}, target: "##{@switcher}")}
        title={site.host}
        class={chip()}
        data-testid="master-band-site"
        data-site={site.id}
      >
        <span class="max-w-[200px] truncate">{site.name}</span>
        <span :if={@counted} class={["text-[10.5px] text-[#a5a1ff]", Components.mono_font()]}>
          {Localized.number(@counted.sites[site.id])}
        </span>
      </button>
      <button
        :if={@more > 0}
        type="button"
        phx-click={JS.show(to: "##{@switcher}-panel") |> JS.focus(to: "##{@switcher}-query")}
        class={chip()}
        data-testid="master-band-more"
      >
        {gettext("{$count :number} more", count: @more)}
      </button>
    </Components.dark_block>
    """
  end

  defp chip,
    do:
      "inline-flex min-w-0 cursor-pointer items-center gap-[7px] rounded-[9px] border border-white/[0.18] bg-white/[0.06] px-2.5 py-1 text-[11.5px] font-bold text-white hover:bg-white/[0.12] pointer-coarse:min-h-11"

  defp text(total, %{all: workflows}),
    do:
      gettext(
        ".input {$sites :number}\n.input {$workflows :number}\n.match $workflows\none {{All {$sites} sites: 1 workflow. Every row names its site, and what you change on it is changed there.}}\n* {{All {$sites} sites: {$workflows} workflows. Every row names its site, and what you change on it is changed there.}}",
        sites: total,
        workflows: workflows
      )

  defp text(total, _uncounted),
    do:
      gettext(
        "All {$sites :number} sites. Every row names its site, and what you change on it is changed there.",
        sites: total
      )
end
