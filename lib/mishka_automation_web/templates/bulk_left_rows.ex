# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.BulkLeftRows do
  @moduledoc """
  The window "Left as they were" of a bulk work (#143), the template of `MishkaAutomation.BulkRow`'s
  `:bulk_left` table: Search over the name and the reason, then one line a workflow with its name (a
  link to it), its site for a master on All sites, and why it was left out.

  ## Test ids

  `bulk-left-table`, `bulk-left-search`, `bulk-left-row`, `bulk-left-skeleton`, `bulk-left-empty`,
  `bulk-left-more`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:filter, :paginate]
  end

  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaGervaz.Table.Templates.Shared

  @impl true
  def name, do: :bulk_left_rows

  @impl true
  def label, do: gettext("Left as they were")

  @impl true
  def icon, do: "hero-queue-list"

  @impl true
  def description, do: gettext("The workflows a bulk action left out, each with its reason")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:q, Helpers.filter_value(state, :q))

    ~H"""
    <div id={@static.id} data-testid="bulk-left-table">
      <form
        id={"#{@static.id}-filter"}
        phx-change="filter"
        phx-submit="filter"
        phx-target={@myself}
        role="search"
        class="pb-3"
      >
        <input
          type="search"
          name="q"
          value={@q || ""}
          maxlength="120"
          phx-debounce="300"
          placeholder={gettext("A workflow or a reason…")}
          aria-label={gettext("Search the workflows left as they were")}
          data-testid="bulk-left-search"
          class="mk-field h-9 w-full rounded-[11px] border border-[#ecebe6] bg-white px-3 text-[12.5px] font-medium text-[#3a382f] outline-none"
        />
      </form>
      <div :if={@loading?} class="mk-late flex flex-col gap-1" data-testid="bulk-left-skeleton">
        <span :for={_ <- 1..4} class="mk-skel h-10 rounded-lg"></span>
      </div>
      <div :if={@failed?}>{render_error(assigns)}</div>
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
        />
      </div>
      <p
        :if={@empty? and !@failed? and !@loading?}
        class="m-0 py-6 text-center text-[12.5px] font-semibold text-[#6f6d68]"
        data-testid="bulk-left-empty"
      >
        {gettext("Nothing here matches")}
      </p>
      <div :if={@state.has_more?} class="mt-2 flex justify-center" data-testid="bulk-left-more">
        <Helpers.load_more static={@static} state={@state} myself={@myself} />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    assigns = assign(assigns, :site, MishkaAutomationWeb.Helpers.site_name(assigns.record))

    ~H"""
    <div
      id={@id}
      role="row"
      class="mk-row flex flex-col gap-0.5 border-b border-[#f0efea] px-1 py-2.5"
      data-testid="bulk-left-row"
    >
      <span class="flex min-w-0 items-center gap-2">
        <.link
          navigate={Routes.workflow_path(@record.workflow_id)}
          class="truncate text-[13px] font-bold text-[#17161a] no-underline hover:underline"
        >
          {@record.name}
        </.link>
        <Components.site_label :if={@site} name={@site} testid="bulk-left-site" />
      </span>
      <span class="text-[12px] font-medium text-[#5c5a54]">{@record.why}</span>
    </div>
    """
  end
end
