# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.HubClientRows do
  @moduledoc """
  The rows of the MCP hub page's Clients (#181), the template of `MishkaAutomation.HubClient`'s
  `:hub_clients` table: one soft card a client, the newest first (the hub's card, kept to `first: 4`,
  draws four and no "Show more clients"; the Clients page draws its own filter row in the table's
  `filter_actions` slot), with its state dot (green
  connected now, rose revoked, ended or off its MCP's list, grey not connected), its name, its kind,
  whom it acts as and when it was last used, the MCP it calls (a chip that says "MCP" before the group's label,
  or a made MCP's key, so it never reads as another client), how many calls it made today and,
  for a master on All sites, its site. Pressing a
  card opens One client (#67).

  On One person's Agent access tab (the table kept to a person, its `person` filter) a client
  that is not revoked carries **Revoke** beside its card, the Agent access part's own press
  (`part_automation.person.agent_access` with `do: "ask_revoke"`), which asks why first
  (`MishkaAutomationWeb.Hub.Actions.person_access/2`). Every row is one box of its stream id,
  with or without Revoke: the browser patches a stream row by its id and its tag together, so a
  row whose root changed tag when it was revoked would stay on the list twice.

  While a read that starts the list afresh runs, the rows fade and three grey rows take their
  place; more than a page ends with "Show more clients".

  ## Test ids

  `hub-client-row` (with `data-state`), `hub-client-skeleton`, `hub-client-empty`, and in each
  row `hub-client-name`, `hub-client-as`, `hub-client-group` (`data-mcp`), `hub-client-calls`, `hub-client-site`,
  `hub-client-off-list`, `hub-client-revoke`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.Hub.SignIns
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Hub.Cells
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  @person_part "automation.person.agent_access"

  @dots %{
    connected: "bg-[#2fa36b] mk-pulse-g",
    idle: "bg-[#cfcdc6]",
    revoked: "bg-[#c4566f]",
    ended: "bg-[#c4566f]",
    off_list: "bg-[#c4566f]"
  }

  @impl true
  def name, do: :hub_client_rows

  @impl true
  def label, do: gettext("Clients")

  @impl true
  def icon, do: "hero-key"

  @impl true
  def description, do: gettext("One card a client of the MCP hub")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:filtered?, Enum.any?([:q, :site, :state], &Helpers.filter_value(state, &1)))
      |> assign(:card?, Map.has_key?(state.fixed_filters || %{}, :first))
      |> assign(:connected_card?, (state.fixed_filters || %{})[:state] == "connected")
      |> assign(:filter_actions, assigns[:filter_actions] || [])

    ~H"""
    <div id={@static.id} data-testid="hub-client-table">
      {render_slot(@filter_actions, %{state: @state, static: @static, myself: @myself})}
      <div :if={@loading?} class="mk-late flex flex-col gap-2" data-testid="hub-client-skeleton">
        <span :for={_ <- 1..3} class="mk-skel h-[50px] rounded-xl"></span>
      </div>

      <div :if={@failed?}>{render_error(assigns)}</div>

      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={["flex flex-col gap-2", @loading? && "mk-stale"]}
        data-testid="hub-client-rows"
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
        class="rounded-xl border border-dashed border-[#e1dfd8] px-4 py-6 text-center"
        data-testid="hub-client-empty"
      >
        <div class={["text-[14px] font-semibold text-[#17161a]", Components.space_font()]}>
          {empty_title(@connected_card?, @filtered?)}
        </div>
        <div class="mt-1 text-xs font-medium text-[#6f6d68]">
          {empty_note(@connected_card?, @filtered?)}
        </div>
      </div>

      <div :if={@state.has_more? and !@card?} class="flex justify-center pt-3">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show more clients")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  # The card's Connected now tab says so when nobody calls; otherwise a filter or a first client.
  defp empty_title(true, _filtered?), do: gettext("No client connected now")
  defp empty_title(false, true), do: gettext("No client matches")
  defp empty_title(false, false), do: gettext("No client yet")

  defp empty_note(true, _filtered?),
    do: gettext("A client shows here while it calls the hub. All lists every client.")

  defp empty_note(false, true), do: gettext("Clear the search or pick All to see every client.")

  defp empty_note(false, false),
    do: gettext("Make an access key for a script, or add the address to your agent.")

  @impl true
  def render_item(assigns) do
    client = assigns.record
    state = Cells.state(client)

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(client))
      |> assign(:client_state, state)
      |> assign(:dot, Map.fetch!(@dots, state))
      |> assign(:site, MishkaAutomationWeb.Helpers.row_site(client, assigns.state))
      |> assign(:revoke?, revoke?(assigns.state, state))

    ~H"""
    <div id={@id} class="flex items-center gap-2">
      <.card record={@record} client_state={@client_state} dot={@dot} site={@site} new?={@new?} />
      <Components.action_button
        :if={@revoke?}
        variant={:danger}
        icon="stop"
        phx-click={revoke_press(@record)}
        class="h-8 flex-none px-3 text-xs"
        data-testid="hub-client-revoke"
      >
        {gettext("Revoke")}
      </Components.action_button>
    </div>
    """
  end

  defp revoke_press(client),
    do: JS.push("part_" <> @person_part, value: %{do: "ask_revoke", id: client.id})

  defp revoke?(%{fixed_filters: %{person: _person}}, state), do: state not in [:revoked, :ended]
  defp revoke?(_table_state, _state), do: false

  attr(:record, :map, required: true)
  attr(:client_state, :atom, required: true)
  attr(:dot, :string, required: true)
  attr(:site, :string, default: nil)
  attr(:new?, :boolean, default: false)

  defp card(assigns) do
    ~H"""
    <.link
      navigate={Routes.hub_client_path(@record.id)}
      role="row"
      data-testid="hub-client-row"
      data-state={@client_state}
      class={[
        "mk-card flex min-w-0 flex-auto items-center gap-[11px] rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-[9px] text-inherit no-underline hover:bg-white",
        @new? && "mk-new"
      ]}
    >
      <span class="relative flex h-[30px] w-[30px] flex-none items-center justify-center rounded-[9px] bg-[#f2f1fc] text-[#4f4bcc]">
        <Components.glyph name={(@record.kind == :key && "key") || "bot"} size={15} />
        <span
          class={[
            "absolute -right-[3px] -bottom-[3px] box-border h-[9px] w-[9px] rounded-full border-2 border-[#faf9f6]",
            @dot
          ]}
          title={Cells.state_text(@client_state, @record)}
        ></span>
      </span>
      <span class="min-w-0 flex-auto">
        <span
          class="block truncate text-[12.5px] font-bold text-[#17161a]"
          data-testid="hub-client-name"
        >
          {@record.name}
        </span>
        <span
          class="block truncate text-[11.5px] font-medium text-[#6f6d68]"
          data-testid="hub-client-as"
        >
          {(@client_state in [:revoked, :ended] && Cells.state_text(@client_state, @record)) ||
            Cells.kind_text(@record)} · {gettext("as {$who}", who: Cells.who(@record))} · {Cells.used_text(
            @record
          )}
        </span>
        <span
          :if={@client_state == :off_list}
          class="block text-[11.5px] font-bold text-[#a23a52]"
          data-testid="hub-client-off-list"
        >
          {Cells.state_text(:off_list)}
        </span>
        <span
          :if={@client_state == :revoked && @record.revoked_why && !SignIns.by_agent?(@record)}
          class="block truncate text-[11.5px] font-medium text-[#6f6d68]"
          title={@record.revoked_why}
          data-testid="hub-client-why"
        >
          {@record.revoked_why}
        </span>
      </span>
      <Components.site_label :if={@site} name={@site} testid="hub-client-site" />
      <span
        class="inline-flex flex-none items-center gap-1 rounded-[7px] bg-[#f2f1ec] px-2 py-0.5 text-[11px] font-bold whitespace-nowrap text-[#5c5a54] max-[640px]:hidden"
        title={gettext("The MCP this client calls")}
        data-testid="hub-client-group"
        data-mcp={@record.group}
      >
        <span class="text-[9.5px] font-extrabold uppercase tracking-[0.06em] text-[#8a877f]">
          {gettext("MCP")}
        </span>
        {Facts.group_label(@record.group)}
      </span>
      <span
        class={[
          Components.mono_font(),
          "flex-none whitespace-nowrap text-[11px] text-[#6f6d68] max-[640px]:hidden"
        ]}
        data-testid="hub-client-calls"
      >
        {Cells.calls_today_text(@record)}
      </span>
    </.link>
    """
  end

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div class="mk-late flex flex-col gap-2" data-testid="hub-client-skeleton">
      <span :for={_ <- 1..3} class="mk-skel h-[50px] rounded-xl"></span>
    </div>
    """
  end
end
