# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.KnowledgeNoteCards do
  @moduledoc """
  Knowledge's Notes (#233), the template of `MishkaAutomation.KnowledgeNote`'s
  `:knowledge_notes` table: the cards two in a row, each its kind's icon, title, source line,
  state, summary, tags, how many runs read it, where it reaches and a small chart of how often
  search found it on each of the last 14 days. A card just saved has an indigo border. A card
  opens its note (#234).

  How many it shows is the page's (`per` in its address, eight at first and four more at each
  "Show 4 more", drawn by the page under the cards). With none: "No note here" with Show all
  notes (`knowledge_clear_all`, the page's).

  ## Test ids

  `knowledge-notes`, `knowledge-note` (with `data-kind` and `data-state`), `knowledge-note-title`,
  `knowledge-notes-skeleton`, `knowledge-notes-empty`, `knowledge-notes-show-all`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Helpers, as: WebHelpers
  alias MishkaAutomationWeb.Knowledge.Words
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @impl true
  def name, do: :knowledge_note_cards

  @impl true
  def label, do: gettext("Notes")

  @impl true
  def icon, do: "hero-book-open"

  @impl true
  def description, do: gettext("Knowledge's notes as cards, two in a row")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assign(assigns, :loading?, state.loading == :loading and state.loading_type != :more)

    ~H"""
    <div id={@static.id} data-testid="knowledge-notes">
      <div
        :if={@loading?}
        class="mk-late mt-3.5 grid grid-cols-2 gap-3 max-[760px]:grid-cols-1"
        data-testid="knowledge-notes-skeleton"
      >
        <span :for={_ <- 1..4} class="mk-skel h-[190px] rounded-[14px]"></span>
      </div>
      <div :if={@failed?}>{render_error(assigns)}</div>
      <div
        id={"#{@static.id}-cards"}
        phx-update="stream"
        class={[
          "mt-3.5 grid grid-cols-2 gap-3 max-[760px]:grid-cols-1",
          @loading? && "mk-stale"
        ]}
      >
        <.render_item
          :for={{id, record} <- @stream}
          id={id}
          record={record}
          static={@static}
          state={@state}
        />
      </div>
      <div
        :if={@empty? and !@failed? and !@loading?}
        class="mt-3.5 flex flex-col items-center gap-1.5 rounded-xl border border-dashed border-[#e1dfd8] px-5 py-[30px] text-center"
        data-testid="knowledge-notes-empty"
      >
        <span class="flex size-10 items-center justify-center rounded-xl bg-[#f2f1ec] text-[#5c5a54]">
          <Components.glyph name="book" size={18} />
        </span>
        <div class="text-sm font-bold text-[#17161a]">{gettext("No note here")}</div>
        <div class="max-w-[440px] text-xs font-medium text-[#6f6d68]">
          {gettext("No note on these shelves has this mix of memory, scope and kind.")}
        </div>
        <button
          type="button"
          phx-click="knowledge_clear_all"
          class="mk-b2 mt-1.5 inline-flex h-9 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-[12.5px] font-bold text-[#3a382f]"
          data-testid="knowledge-notes-show-all"
        >
          {gettext("Show all notes")}
        </button>
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    note = assigns.record

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(note))
      |> assign(:site, WebHelpers.row_site(note, assigns.state))
      |> assign(:kind, Words.kind(note.kind))
      |> assign(:pill, Words.state(note))
      |> assign(:bars, Words.bars(note.finds))

    ~H"""
    <.link
      id={@id}
      navigate={Routes.knowledge_note_path(@record.id)}
      class={[
        "mk-card block rounded-[14px] border bg-white p-3.5 text-inherit no-underline",
        (@new? && "border-[#c3c1f0] [animation:mk-new_2.4s_ease-out]") || "border-[#ecebe6]"
      ]}
      data-testid="knowledge-note"
      data-kind={@record.kind}
      data-state={@record.state}
    >
      <div class="flex items-center gap-[9px]">
        <span class={[
          "flex size-[30px] flex-none items-center justify-center rounded-[9px]",
          @kind.tile
        ]}>
          <Components.glyph name={@kind.icon} size={15} />
        </span>
        <div class="min-w-0 flex-auto">
          <div
            class="truncate text-[13px] font-bold text-[#17161a]"
            data-testid="knowledge-note-title"
          >
            {@record.title}
          </div>
          <div class={["truncate text-[10.5px] text-[#6f6d68]", Components.mono_font()]}>
            {@record.source || @kind.label}
          </div>
          <div :if={@site} class="truncate">
            <Components.site_label name={@site} testid="knowledge-note-site" />
          </div>
        </div>
        <span class={[
          "whitespace-nowrap rounded-[20px] px-[9px] py-[3px] text-[10.5px] font-bold",
          @pill.pill
        ]}>
          {@pill.label}
        </span>
      </div>
      <div class="mt-[9px] min-h-[54px] text-xs font-medium leading-[1.5] text-[#5c5a54] [overflow-wrap:anywhere]">
        {@record.summary}
      </div>
      <div class="mt-[9px] flex flex-wrap items-center gap-[5px]">
        <Components.chip :for={tag <- Enum.take(@record.tags || [], 4)}>{tag}</Components.chip>
        <span class={["ml-auto text-[11px] text-[#6f6d68]", Components.mono_font()]}>
          {Words.runs_read(@record.runs_read)}
        </span>
      </div>
      <div class="mt-2.5 flex items-end gap-2.5 border-t border-[#f0efea] pt-2.5">
        <span class="max-w-[55%] truncate text-[11px] font-bold text-[#4f4bcc]">
          {Words.scope_line(@record)}
        </span>
        <span class="flex h-4 flex-auto items-end gap-[2px]" aria-hidden="true">
          <span
            :for={bar <- @bars}
            class="flex-1 rounded-[2px] bg-[#cfcdf5]"
            style={"height: #{bar}px"}
          ></span>
        </span>
        <span class="whitespace-nowrap text-[10.5px] font-medium text-[#6f6d68]">
          {gettext("found, 14 days")}
        </span>
      </div>
    </.link>
    """
  end

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div class="mk-late mt-3.5 grid grid-cols-2 gap-3" data-testid="knowledge-notes-skeleton">
      <span :for={_ <- 1..4} class="mk-skel h-[190px] rounded-[14px]"></span>
    </div>
    """
  end
end
