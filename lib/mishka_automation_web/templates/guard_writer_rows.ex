# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.GuardWriterRows do
  @moduledoc """
  The rows of the "Known writers" window of a trigger (#392), the template of `MishkaAutomation.GuardWriter`'s
  `:guard_writers` table: each writer's name and when they were added, found by name, with Take away for who may
  publish the workflow (`guard_writer_off` of the Triggers tab, `MishkaAutomationWeb.Triggers.Tab`).

  ## Test ids

  `guard-writers-table`, `guard-writer-search`, `guard-writer` (with `data-name`), `guard-writer-off`, `guard-writers-empty`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:filter, :paginate]
  end

  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  @tab "#workflow-tab-triggers"

  @impl true
  def name, do: :guard_writer_rows

  @impl true
  def label, do: gettext("Known writers")

  @impl true
  def icon, do: "hero-users"

  @impl true
  def description, do: gettext("One row a writer a person knows at a trigger")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:q, Helpers.filter_value(state, :q))

    ~H"""
    <div id={@static.id} data-testid="guard-writers-table">
      <form
        id={"#{@static.id}-filter"}
        phx-change="filter"
        phx-submit="filter"
        phx-target={@myself}
        role="search"
        class="pb-2.5"
      >
        <div class="relative">
          <input
            type="text"
            name="q"
            value={@q || ""}
            placeholder={gettext("Search by name…")}
            aria-label={gettext("Search the known writers")}
            phx-debounce="300"
            data-testid="guard-writer-search"
            class="mk-field h-9 w-full rounded-[11px] border border-[#ecebe6] bg-white pr-[13px] pl-[34px] text-[12.5px] font-medium text-[#3a382f] outline-none"
          />
          <span class="pointer-events-none absolute top-2.5 left-[11px] flex text-[#6f6d68]">
            <Components.glyph name="search" size={15} />
          </span>
        </div>
      </form>

      <div :if={@loading?} class="mk-late flex flex-col gap-[7px]">
        <span :for={_ <- 1..2} class="mk-skel h-[46px] rounded-xl"></span>
      </div>

      <div :if={@failed?}>{render_error(assigns)}</div>

      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={["flex flex-col gap-[7px]", @loading? && "mk-stale"]}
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
        class="rounded-xl border border-dashed border-[#e1dfd8] px-4 py-5 text-center text-xs font-medium text-[#6f6d68]"
        data-testid="guard-writers-empty"
      >
        {if @q,
          do: gettext("No name matches."),
          else: gettext("Nobody is known here yet. Everybody has the number of a new writer.")}
      </div>

      <div :if={@state.has_more?} class="flex justify-center py-3">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show more writers")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(assigns.record))
      |> assign(:off, JS.push("guard_writer_off", value: %{id: assigns.record.id}, target: @tab))

    ~H"""
    <div
      id={@id}
      class={[
        "flex items-center gap-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5",
        @new? && "mk-new"
      ]}
      data-testid="guard-writer"
      data-name={@record.name}
    >
      <span class="min-w-0 flex-auto">
        <span class="block truncate text-[13px] font-bold text-[#17161a]">{@record.name}</span>
        <span class="block text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("Known since {$day}", day: Localized.date(@record.inserted_at, :yMMMd))}
        </span>
      </span>
      <button
        type="button"
        phx-click={@off}
        aria-label={gettext("Take {$name} away", name: @record.name)}
        class="mk-b2 inline-flex h-8 flex-none cursor-pointer items-center rounded-[9px] border border-[#f0d5dc] bg-white px-3 text-xs font-bold text-[#a23a52]"
        data-testid="guard-writer-off"
      >
        {gettext("Take away")}
      </button>
    </div>
    """
  end

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div class="mk-late flex flex-col gap-2">
      <span :for={_ <- 1..2} class="mk-skel h-[46px] rounded-xl"></span>
    </div>
    """
  end
end
