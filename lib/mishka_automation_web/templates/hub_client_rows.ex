# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.HubClientRows do
  @moduledoc """
  The rows of the MCP hub page's Clients (#181), the template of `MishkaAutomation.HubClient`'s
  `:hub_clients` table: one soft card a client, the newest first, with its state dot (green
  connected now, rose revoked or ended, grey not connected), its name, its kind and whom it acts
  as, its tool group, when it was last used and, for a master on All sites, its site. Pressing a
  card opens One client (#67).

  While a read that starts the list afresh runs, the rows fade and three grey rows take their
  place; more than a page ends with "Show more clients".

  ## Test ids

  `hub-client-row` (with `data-state`), `hub-client-skeleton`, `hub-client-empty`, and in each
  row `hub-client-name`, `hub-client-as`, `hub-client-group`, `hub-client-used`, `hub-client-site`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Hub.Cells
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @dots %{
    connected: "bg-[#2fa36b] animate-[mk-pulse_2s_infinite]",
    idle: "bg-[#cfcdc6]",
    revoked: "bg-[#c4566f]",
    ended: "bg-[#c4566f]"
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
      |> assign(:filtered?, Map.get(state.filter_values, :connected) == "true")

    ~H"""
    <div id={@static.id} data-testid="hub-client-table">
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
          {(@filtered? && gettext("No client is connected now")) || gettext("No client yet")}
        </div>
        <div class="mt-1 text-xs font-medium text-[#6f6d68]">
          {(@filtered? &&
              gettext("A client shows here while it calls the hub. Show All to see every one.")) ||
            gettext("Make an access key for a script, or add the address to your agent.")}
        </div>
      </div>

      <div :if={@state.has_more?} class="flex justify-center pt-3">
        <Shared.render_load_more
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

  @impl true
  def render_item(assigns) do
    client = assigns.record
    state = Cells.state(client)

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(client))
      |> assign(:client_state, state)
      |> assign(:dot, Map.fetch!(@dots, state))
      |> assign(:site, MishkaAutomationWeb.Helpers.site_name(client))

    ~H"""
    <.link
      id={@id}
      navigate={Routes.hub_client_path(@record.id)}
      role="row"
      data-testid="hub-client-row"
      data-state={@client_state}
      class={[
        "mk-card flex items-center gap-[11px] rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-[9px] text-inherit no-underline hover:bg-white",
        @new? && "mk-new"
      ]}
    >
      <span class="relative flex h-[30px] w-[30px] flex-none items-center justify-center rounded-[9px] bg-[#f2f1fc] text-[#4f4bcc]">
        <Components.glyph name={(@record.kind == :agent && "bot") || "key"} size={15} />
        <span
          class={[
            "absolute -right-[3px] -bottom-[3px] box-border h-[9px] w-[9px] rounded-full border-2 border-[#faf9f6]",
            @dot
          ]}
          title={Cells.state_text(@client_state)}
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
          {(@client_state in [:revoked, :ended] && Cells.state_text(@client_state)) ||
            Cells.kind_text(@record)} · {gettext("as %{who}", who: Cells.who(@record))}
        </span>
      </span>
      <Components.site_label :if={@site} name={@site} testid="hub-client-site" />
      <span
        class="flex-none rounded-[7px] bg-[#f2f1ec] px-2 py-0.5 text-[11px] font-bold text-[#5c5a54] max-[640px]:hidden"
        data-testid="hub-client-group"
      >
        {@record.group}
      </span>
      <span
        class={[
          Components.mono_font(),
          "flex-none whitespace-nowrap text-[11px] text-[#6f6d68] max-[640px]:hidden"
        ]}
        data-testid="hub-client-used"
      >
        {Cells.used_text(@record)}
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
