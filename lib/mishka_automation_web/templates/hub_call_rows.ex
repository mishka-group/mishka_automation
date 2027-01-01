# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.HubCallRows do
  @moduledoc """
  The lines of "Every call, as it happens" (#181) and of One client's Calls tab (#67), the template
  of `MishkaAutomation.HubCall`'s `:hub_calls` table, drawn on the dark box the page puts it in:
  one line a call, the newest first, with its time, its client, its tool and how it ended,
  and how long it took (or that it waits for a person). A new call slides in at the top. Pressing
  a line sends `hub_call_open`, which opens its drawer.

  ## Test ids

  `hub-call-row` (with `data-outcome`), `hub-call-skeleton`, `hub-call-empty`, and in each line
  `hub-call-time`, `hub-call-line`, `hub-call-ms`, `hub-call-site`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:filter, :paginate]
  end

  alias MishkaAutomationWeb.{Components, PageFilters}
  alias MishkaAutomationWeb.Hub.Cells
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  @impl true
  def name, do: :hub_call_rows

  @impl true
  def label, do: gettext("Every call")

  @impl true
  def icon, do: "hero-command-line"

  @impl true
  def description, do: gettext("One line a call through the MCP hub")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:not_done?, Helpers.filter_value(state, :outcome) == "not_done")

    ~H"""
    <div id={@static.id} data-testid="hub-call-table">
      <PageFilters.site
        :if={(@state.fixed_filters || %{}) == %{}}
        table={%{state: @state, static: @static, myself: @myself}}
        class={["mb-2.5", PageFilters.beside()]}
        testid="hub-calls-site-filter"
      />

      <div :if={@loading?} class="mk-late flex flex-col gap-1" data-testid="hub-call-skeleton">
        <span :for={_ <- 1..5} class="h-[22px] rounded-[7px] bg-white/10"></span>
      </div>

      <div :if={@failed?}>{render_error(assigns)}</div>

      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={[
          Components.mono_font(),
          "flex flex-col gap-0.5 text-[11px] leading-[1.5]",
          @loading? && "mk-stale"
        ]}
        data-testid="hub-call-rows"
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
        class="rounded-[11px] border border-dashed border-white/20 px-4 py-5 text-center text-[12.5px] font-semibold text-[#cfccc4]"
        data-testid="hub-call-empty"
      >
        {(@not_done? && gettext("Nothing was refused or sent back.")) || gettext("No call yet")}
        <span :if={!@not_done?} class="mt-1 block text-[11.5px] font-medium text-[#a8a5a0]">
          {gettext("Each call an agent makes through the hub shows here as it happens.")}
        </span>
      </div>

      <div :if={@state.has_more?} class="flex justify-start pt-2">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show older calls")}
          class="inline-flex h-7 cursor-pointer items-center rounded-[8px] border border-white/20 bg-white/10 px-[11px] max-[640px]:h-11 text-[11px] font-bold text-white hover:bg-white/15"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    call = assigns.record

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(call))
      |> assign(:zone, Cells.zone(assigns.state))
      |> assign(:open, open(assigns.static, call))
      |> assign(:site, MishkaAutomationWeb.Helpers.row_site(call, assigns.state))

    ~H"""
    <button
      id={@id}
      type="button"
      phx-click={@open}
      role="row"
      data-testid="hub-call-row"
      data-outcome={@record.outcome}
      class={[
        "flex w-full cursor-pointer items-start gap-2.5 rounded-[7px] border-0 bg-transparent px-1.5 py-1 text-left font-[inherit] hover:bg-white/5 max-[640px]:min-h-11 max-[640px]:items-center",
        @new? && "mk-in"
      ]}
    >
      <span class="flex-none text-[#8a877f]" data-testid="hub-call-time">
        {Cells.time_text(@record, @zone)}
      </span>
      <span
        class={["min-w-0 flex-auto [overflow-wrap:anywhere]", Cells.line_tone(@record)]}
        title={Cells.line_text(@record)}
        data-testid="hub-call-line"
      >
        {Cells.line_text(@record)}
      </span>
      <span
        :if={@site}
        class="flex-none rounded-[6px] bg-white/10 px-1.5 text-[10.5px] font-bold text-[#dcd9d0]"
        data-testid="hub-call-site"
      >
        {@site}
      </span>
      <span class="flex-none text-[#8a877f]" data-testid="hub-call-ms">{Cells.ms_text(@record)}</span>
    </button>
    """
  end

  defp open(static, record) do
    case Shared.row_event(static, record) do
      {event, values} -> JS.push(event, value: values)
      nil -> nil
    end
  end

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div class="mk-late flex flex-col gap-1" data-testid="hub-call-skeleton">
      <span :for={_ <- 1..5} class="h-[22px] rounded-[7px] bg-white/10"></span>
    </div>
    """
  end
end
