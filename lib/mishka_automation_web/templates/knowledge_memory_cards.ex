# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.KnowledgeMemoryCards do
  @moduledoc """
  Knowledge's Memories (#233), the template of `MishkaAutomation.KnowledgeMemory`'s
  `:knowledge_memories` table: four cards in a row, each its icon, name, system, a kind pill
  (Shared with the site, One project, Yours alone), how many notes it holds (a memory of a linked
  system: how many pages it searches where they are, and that it is read only), who reads it and
  the people who use it. Pressing a card, or Enter or Space on it, keeps the notes to it
  (`knowledge_memory`, the page's, which writes `mem` in the address) and lights it (the table's
  `picked`, read from the same `mem`): a two-pixel indigo border, a tint and a "Showing" badge with
  a check, which a hover's shadow cannot hide. A press also focuses the Notes heading
  (`#notes-heading`), so the list comes into view; pressing it again only clears the filter. The
  skeleton shows on the first read alone: a read again after a press keeps the cards where they
  are, so nothing above the list moves. A memory just
  made shows a short highlight.

  ## Test ids

  `knowledge-memories`, `knowledge-memory` (with `data-kind` and `aria-pressed`),
  `knowledge-memory-showing` (on the picked one), `knowledge-memory-name`, `knowledge-memory-count`, `knowledge-memory-used`, `knowledge-memories-skeleton`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomation.Knowledge.Systems
  alias MishkaAutomationWeb.{Components, Pickers}
  alias MishkaAutomationWeb.Helpers, as: WebHelpers
  alias MishkaAutomationWeb.Knowledge.Words
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  @impl true
  def name, do: :knowledge_memory_cards

  @impl true
  def label, do: gettext("Memories")

  @impl true
  def icon, do: "hero-book-open"

  @impl true
  def description, do: gettext("Knowledge's memories as cards, four in a row")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assign(assigns, :loading?, state.loading == :loading and state.loading_type == :initial)

    ~H"""
    <div id={@static.id} data-testid="knowledge-memories">
      <div
        :if={@loading?}
        class="mk-late mt-3.5 grid grid-cols-4 gap-3 max-[1100px]:grid-cols-2 max-[640px]:grid-cols-1"
        data-testid="knowledge-memories-skeleton"
      >
        <span :for={_ <- 1..4} class="mk-skel h-[150px] rounded-[14px]"></span>
      </div>
      <div :if={@failed?}>{render_error(assigns)}</div>
      <div
        id={"#{@static.id}-cards"}
        phx-update="stream"
        class={[
          "mt-3.5 grid grid-cols-4 gap-3 max-[1100px]:grid-cols-2 max-[640px]:grid-cols-1",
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
      <div :if={@state.has_more?} class="mt-3 flex justify-center">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show more memories")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    memory = assigns.record
    picked = Map.get(assigns.state.filter_values || %{}, :picked)

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(memory))
      |> assign(:site, WebHelpers.row_site(memory, assigns.state))
      |> assign(:on?, picked == memory.id)
      |> assign(:look, Words.memory_kind(memory.kind))
      |> assign(:people, people(memory))
      |> assign(:system, Systems.get(memory.system))

    ~H"""
    <button
      id={@id}
      type="button"
      phx-click={pick(@record.id, @on?)}
      aria-pressed={to_string(@on?)}
      aria-controls="notes"
      title={(@on? && gettext("Showing its notes. Press again to show all notes.")) || nil}
      class={[
        "mk-card relative block cursor-pointer rounded-[14px] text-left text-[#1b1a18] focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#5b57d6]",
        (@on? && "border-2 border-[#5b57d6] bg-[#f4f3ff] p-[13px]") ||
          (@new? && "border border-[#c3c1f0] bg-white p-3.5 [animation:mk-new_2.4s_ease-out]") ||
          "border border-[#ecebe6] bg-white p-3.5"
      ]}
      data-testid="knowledge-memory"
      data-id={@record.id}
      data-kind={@record.kind}
    >
      <span
        :if={@on?}
        class="absolute top-2.5 right-2.5 inline-flex items-center gap-1 rounded-[20px] bg-[#5b57d6] py-[3px] pr-2 pl-1.5 text-[10.5px] font-bold text-white"
        data-testid="knowledge-memory-showing"
      >
        <Components.glyph name="check" size={11} stroke="2.6" />{gettext("Showing")}
      </span>
      <span class={["flex items-center gap-[9px]", @on? && "pr-[78px]"]}>
        <span class={[
          "flex size-[34px] flex-none items-center justify-center rounded-[10px]",
          @look.tile
        ]}>
          <Components.glyph name={@look.icon} size={16} />
        </span>
        <span class="min-w-0 flex-auto">
          <span
            class={[
              "block truncate text-[14.5px] font-semibold text-[#17161a]",
              Components.space_font()
            ]}
            data-testid="knowledge-memory-name"
          >
            {Pickers.memory_name(@record)}
          </span>
          <span class="block text-[11px] font-medium text-[#6f6d68]">
            {Systems.label(@system)}
          </span>
          <span :if={@site} class="block truncate">
            <Components.site_label name={@site} testid="knowledge-memory-site" />
          </span>
        </span>
      </span>
      <span class="mt-2.5 flex flex-wrap gap-[5px]">
        <span class={["rounded-[20px] px-[9px] py-[3px] text-[10.5px] font-bold", @look.pill]}>
          {Words.memory_kind_text(@record.kind)}
        </span>
        <Components.chip testid="knowledge-memory-count">
          {count(@system, @record)}
        </Components.chip>
      </span>
      <span
        class="mt-[9px] block text-[11.5px] font-medium text-[#6f6d68]"
        data-testid="knowledge-memory-used"
      >
        {used(@system, @record)}
      </span>
      <span class="mt-[9px] flex items-center gap-1">
        <Components.avatar :for={name <- @people} name={name} />
        <span class="ml-1 text-[11px] font-medium text-[#6f6d68]">{who(@record)}</span>
      </span>
    </button>
    """
  end

  # A card not pressed also focuses the Notes heading as it is pressed, in the browser, so the list
  # it filters comes into view at once and nothing waits on the reply; a pressed one only clears.
  defp pick(id, true), do: JS.push("knowledge_memory", value: %{id: id})

  defp pick(id, false),
    do: "knowledge_memory" |> JS.push(value: %{id: id}) |> JS.focus(to: "#notes-heading")

  defp people(%{kind: :personal} = memory), do: List.wrap(memory.owner_text)

  defp people(%{kind: :project, project: %{members: members}}) when is_list(members),
    do: members |> Enum.map(& &1.user_text) |> Enum.reject(&is_nil/1)

  defp people(_memory), do: []

  defp count(%{linked: true}, memory), do: Words.pages(memory.pages_count)
  defp count(_system, memory), do: Words.notes(memory.notes_count)

  defp used(%{linked: true}, memory),
    do: gettext("{$used} · read only", used: used(memory))

  defp used(_system, memory), do: used(memory)

  defp used(%{kind: :shared}), do: gettext("Read by every workflow and bot of the site")

  defp used(%{kind: :project, project: %{name: _name} = project}),
    do: gettext("Read by the workflows of {$project}", project: Pickers.project_name(project))

  defp used(%{kind: :project}), do: gettext("Read by the workflows of its project")
  defp used(%{kind: :personal}), do: gettext("Found only in your own searches, never by a run")

  defp who(%{kind: :shared} = memory) do
    case Words.site_name(memory.site_id) do
      nil -> gettext("everyone on this site")
      site -> gettext("everyone on {$site}", site: site)
    end
  end

  defp who(%{kind: :project, project: %{member_count: count}}) when is_integer(count),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 person}}\n* {{{$count} people}}",
        count: count
      )

  defp who(%{kind: :personal}), do: gettext("only you")
  defp who(_memory), do: ""

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div class="mk-late mt-3.5 grid grid-cols-4 gap-3" data-testid="knowledge-memories-skeleton">
      <span :for={_ <- 1..4} class="mk-skel h-[150px] rounded-[14px]"></span>
    </div>
    """
  end
end
