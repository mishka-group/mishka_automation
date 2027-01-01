# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.KnowledgeWaitingItems do
  @moduledoc """
  "Waiting or failed" in a memory system's drawer on Knowledge (#239), the template of
  `MishkaAutomation.KnowledgeItem`'s `:knowledge_waiting_items` table: a small table with the
  item, its state (Waits, Failed), why and, for a failed one, Try again, Index it anyway (held back
  because it looks private) and Skip. An item that
  starts to wait slides in; one that is indexed or skipped leaves. Its view `:memory_pages` (the
  pages of a memory of a linked system) is drawn by
  `MishkaAutomationWeb.Templates.KnowledgeMemoryPages`.

  ## Test ids

  `knowledge-waiting`, `knowledge-waiting-item` (with `data-state`), `knowledge-waiting-skeleton`,
  `knowledge-waiting-empty`, `knowledge-waiting-more`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Helpers, as: WebHelpers
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaAutomationWeb.Templates.KnowledgeMemoryPages
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @grid "grid grid-cols-[minmax(0,1.1fr)_58px_minmax(0,1.4fr)_auto] gap-x-2.5"

  @impl true
  def name, do: :knowledge_waiting_items

  @impl true
  def label, do: gettext("Waiting or failed")

  @impl true
  def icon, do: "hero-clock"

  @impl true
  def description, do: gettext("The items a memory system waits on or could not index")

  @impl true
  def render(%{static: %{view: :memory_pages}} = assigns),
    do: KnowledgeMemoryPages.render(assigns)

  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:grid, @grid)

    ~H"""
    <div id={@static.id} data-testid="knowledge-waiting">
      <div
        :if={@loading?}
        class="mk-late flex flex-col gap-1"
        data-testid="knowledge-waiting-skeleton"
      >
        <span :for={_ <- 1..3} class="mk-skel h-8 rounded-lg"></span>
      </div>
      <div :if={@failed?}>{render_error(assigns)}</div>
      <div
        :if={!@empty? or @loading?}
        class="overflow-hidden rounded-xl border border-[#ecebe6]"
      >
        <div class={[
          @grid,
          "bg-[#faf9f6] px-3 py-2 text-[11px] font-bold text-[#5c5a54]"
        ]}>
          <span>{gettext("Item")}</span>
          <span>{gettext("State")}</span>
          <span>{gettext("Why")}</span>
          <span></span>
        </div>
        <div
          id={"#{@static.id}-rows"}
          phx-update="stream"
          class={["flex flex-col", @loading? && "mk-stale"]}
        >
          <.render_item
            :for={{id, record} <- @stream}
            id={id}
            record={record}
            static={@static}
            state={@state}
            myself={@myself}
          />
        </div>
      </div>
      <div
        :if={@empty? and !@failed? and !@loading?}
        class="rounded-xl border border-[#cfe9dc] bg-[#edf7f1] px-3 py-2.5 text-xs font-semibold text-[#177a53]"
        data-testid="knowledge-waiting-empty"
      >
        {gettext("Nothing waits and nothing failed. Every item is in search.")}
      </div>
      <div
        :if={@state.has_more?}
        class="mt-2 flex justify-center"
        data-testid="knowledge-waiting-more"
      >
        <Helpers.load_more static={@static} state={@state} myself={@myself} />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(%{static: %{view: :memory_pages}} = assigns),
    do: KnowledgeMemoryPages.render_item(assigns)

  def render_item(assigns) do
    item = assigns.record

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(item))
      |> assign(:site, WebHelpers.row_site(item, assigns.state))
      |> assign(:failed?, item.state == :failed)
      |> assign(:grid, @grid)
      |> assign(
        :actions,
        Enum.filter(assigns.static.row_actions, &Shared.action_visible?(&1, item, assigns.state))
      )

    ~H"""
    <div
      id={@id}
      class={[
        @grid,
        "items-center border-t border-[#f0efea] px-3 py-[9px] text-xs font-semibold text-[#3a382f] first:border-t-0",
        @new? && "[animation:mk-in_.3s]"
      ]}
      data-testid="knowledge-waiting-item"
      data-state={@record.state}
    >
      <span class="min-w-0 [overflow-wrap:anywhere]">
        {@record.title || gettext("An item")}
        <Components.site_label :if={@site} name={@site} testid="knowledge-waiting-site" />
      </span>
      <span class={(@failed? && "text-[#a23a52]") || "text-[#8a5a00]"}>
        {(@failed? && gettext("Failed")) || gettext("Waits")}
      </span>
      <span class="min-w-0 [overflow-wrap:anywhere] font-medium text-[#5c5a54]">{why(@record)}</span>
      <span class="flex flex-wrap items-center gap-1.5">
        <Shared.render_row_actions
          :if={@actions != []}
          row_actions={@actions}
          record={@record}
          static={@static}
          state={@state}
          myself={@myself}
        />
      </span>
    </div>
    """
  end

  @doc "Why an item waits or failed, in the board's words."
  @spec why(map()) :: String.t()
  def why(%{state: :failed, failure: failure}) when is_binary(failure) and failure != "",
    do: failure

  def why(%{state: :failed}), do: gettext("It could not be indexed")
  def why(_item), do: gettext("It is indexed in a moment")

  @impl true
  def render_loading(%{static: %{view: :memory_pages}} = assigns),
    do: KnowledgeMemoryPages.render_loading(assigns)

  def render_loading(assigns) do
    ~H"""
    <div class="mk-late flex flex-col gap-1" data-testid="knowledge-waiting-skeleton">
      <span :for={_ <- 1..3} class="mk-skel h-8 rounded-lg"></span>
    </div>
    """
  end
end
