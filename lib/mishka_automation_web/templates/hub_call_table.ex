# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.HubCallTable do
  @moduledoc """
  The Calls tab of one server and of one client of the MCP hub (#66, #67, design boards Server and
  Client): `MishkaAutomation.HubCall`'s `:hub_calls` table on a white card, a row a call, the
  newest first: its time in the site's zone, with the day of an earlier one, its caller, its tool with why it did not run, how it ended and how
  long it took. A table kept to one client (its `client` filter) has no Caller column. A new call
  slides in at the top; pressing a row sends `hub_call_open`, which opens its drawer. Below 980px
  each row is a card with its labels.

  `MishkaAutomationWeb.Hub.CallsBlock` draws it with its filter; the hub page's dark log is
  `MishkaAutomationWeb.Templates.HubCallRows`.

  ## Test ids

  `hub-call-row` (with `data-outcome`), `hub-call-skeleton`, `hub-call-empty`, and in each row
  `hub-call-time`, `hub-call-caller`, `hub-call-line`, `hub-call-why`, `hub-call-result`,
  `hub-call-ms`, `hub-call-site`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Hub.Cells
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  @with_caller "grid-cols-[96px_minmax(0,1fr)_minmax(0,1.7fr)_140px_84px]"
  @no_caller "grid-cols-[96px_minmax(0,1.6fr)_140px_84px]"

  @impl true
  def name, do: :hub_call_table

  @impl true
  def label, do: gettext("Calls")

  @impl true
  def icon, do: "hero-table-cells"

  @impl true
  def description, do: gettext("One row a call, with how it ended")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:kept?, Helpers.filter_value(state, :outcome) not in [nil, ""])
      |> assign(:caller?, caller?(state))
      |> assign(:cols, cols(state))

    ~H"""
    <div id={@static.id} role="table" data-testid="hub-call-table">
      <Components.list_head cols={@cols} class={Components.card_mode(:head)}>
        <span>{gettext("Time")}</span>
        <span :if={@caller?}>{gettext("Caller")}</span>
        <span>{gettext("Tool")}</span>
        <span>{gettext("Result")}</span>
        <span class="text-right">{gettext("Took")}</span>
      </Components.list_head>

      <div :if={@loading?} data-testid="hub-call-skeleton">
        <Components.list_state status={:loading} rows={5} />
      </div>

      <div :if={@failed?} class="px-5 py-4">{render_error(assigns)}</div>

      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={["max-[980px]:px-5 max-[980px]:pt-1", @loading? && "mk-stale"]}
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

      <Components.list_state
        :if={@empty? and !@failed? and !@loading?}
        status={:empty}
        title={(@kept? && gettext("No call of this kind")) || gettext("No call yet")}
        text={
          (@kept? && gettext("None of its calls ended this way.")) ||
            gettext("Each call shows here as it happens.")
        }
        testid="hub-call-empty"
      />

      <div :if={@state.has_more?} class="flex justify-center px-5 py-3">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show older calls")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] max-[640px]:h-11 text-xs font-bold text-[#3a382f]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  defp caller?(%{fixed_filters: %{client: _one}}), do: false
  defp caller?(_state), do: true

  defp cols(state), do: if(caller?(state), do: @with_caller, else: @no_caller)

  @impl true
  def render_item(assigns) do
    call = assigns.record

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(call))
      |> assign(:zone, Cells.zone(assigns.state))
      |> assign(:caller?, caller?(assigns.state))
      |> assign(:cols, cols(assigns.state))
      |> assign(:press, press(assigns.static, call))
      |> assign(:site, MishkaAutomationWeb.Helpers.row_site(call, assigns.state))

    ~H"""
    <button
      id={@id}
      type="button"
      phx-click={@press}
      role="row"
      class={[
        "mk-row grid w-full cursor-pointer items-center gap-3 border-0 border-b border-[#f0efea] bg-transparent px-5 py-2.5 text-left font-[inherit] max-[980px]:bg-white",
        @cols,
        Components.card_mode(:row),
        @new? && "mk-new"
      ]}
      data-testid="hub-call-row"
      data-outcome={@record.outcome}
    >
      <span class={[Components.mono_font(), "text-xs text-[#5c5a54]", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Time")}</Components.card_label>
        <span data-testid="hub-call-time">{Cells.time_text(@record, @zone)}</span>
      </span>
      <span :if={@caller?} class={["min-w-0", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Caller")}</Components.card_label>
        <span
          class="block max-w-full truncate text-[12.5px] font-bold text-[#17161a]"
          data-testid="hub-call-caller"
        >
          {Cells.client_name(@record)}
        </span>
        <Components.site_label :if={@site} name={@site} testid="hub-call-site" />
      </span>
      <span class={["min-w-0", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Tool")}</Components.card_label>
        <span
          class={[
            Components.mono_font(),
            "block max-w-full truncate text-xs font-bold text-[#17161a]"
          ]}
          title={@record.tool}
          data-testid="hub-call-line"
        >
          {@record.tool || "—"}
        </span>
        <span
          :if={why = Cells.why_text(@record)}
          class="block max-w-full truncate text-[11.5px] font-medium text-[#6f6d68]"
          title={why}
          data-testid="hub-call-why"
        >
          {why}
        </span>
      </span>
      <span class={Components.card_mode(:cell)} data-testid="hub-call-result">
        <Components.card_label>{gettext("Result")}</Components.card_label>
        <Frame.pill
          tone={Cells.result_tone(@record.outcome)}
          label={Cells.result_text(@record.outcome)}
        />
      </span>
      <span class={[
        Components.mono_font(),
        "text-right text-xs text-[#5c5a54]",
        Components.card_mode(:cell)
      ]}>
        <Components.card_label>{gettext("Took")}</Components.card_label>
        <span data-testid="hub-call-ms">{Cells.ms_text(@record)}</span>
      </span>
    </button>
    """
  end

  defp press(static, record) do
    case Shared.row_event(static, record) do
      {event, values} -> JS.push(event, value: values)
      nil -> nil
    end
  end

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div data-testid="hub-call-skeleton">
      <Components.list_state status={:loading} rows={5} />
    </div>
    """
  end
end
