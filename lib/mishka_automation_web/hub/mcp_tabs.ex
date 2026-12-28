# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.McpTabs do
  @moduledoc """
  One MCP's tabs and the pieces above them (#188, design board MCP), each given the MCP as
  `record` (a `MishkaAutomation.Hub.Page.McpPage` map) and the page's context
  (`%{actor:, site_id:, record:, origin:, registration?:}`). A press sends the page an event
  (`head_<key>`, `hub_mcp_people_add`, `hub_mcp_person_off`), so a tab draws and the page decides.

    * `banner/1`: a built-in MCP says that it comes with the site; a paused MCP waits; a made MCP with tools nothing
      offers now says how many, with Edit the MCP.
    * `tiles/1`: its tools (how many read, how many change, listed at once or searched), its
      people, its live keys and sign-ins, its calls today.
    * `MishkaAutomationWeb.Hub.McpTools`: its tools, and "What I get" for one person.
    * `people/1`: the people on its list (`MishkaAutomation.HubMcpPerson`'s live table), with Add
      people and Take off the list; for any other MCP who has a key or a sign-in on it
      (`MishkaAutomationWeb.Hub.McpUsers`).
    * `keys/1`: its keys and sign-ins (the hub's live clients table kept to its key), with New key.
    * `calls/1`: its calls (the hub's live call log kept to its key).
    * `connect/1`: its address, the name an agent keeps it under, its OAuth scope, who may use it,
      and each agent's setup (`MishkaAutomationWeb.Hub.Connect`).

  ## Test ids

  `hub-mcp-banner` (`data-tone`), `hub-mcp-numbers` (each `hub-mcp-number-<tools|people|keys|calls>`),
  `hub-mcp-people`, `hub-mcp-people-add`, `hub-mcp-keys-tab`, `hub-mcp-new-key`,
  `hub-mcp-calls-tab`, `hub-mcp-connect` (with `hub-mcp-connect-row` each `data-row`); the
  tools tab's own in `MishkaAutomationWeb.Hub.McpTools`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Page.{Facts, McpPage}
  alias MishkaAutomation.Hub.ToolVectors
  alias MishkaAutomation.{HubCall, HubMcp}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Hub.{Connect, McpWindow}
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"

  @doc "The class of a tab's card."
  @spec card() :: String.t()
  def card, do: @card

  ## Above the tabs

  attr(:view, :map, required: true)
  attr(:manage?, :boolean, default: false)

  @doc "The note above the numbers: read only, closed by a master, paused, or tools nothing offers now."
  def banner(%{view: %{built_in?: true}} = assigns) do
    ~H"""
    <section
      class="flex flex-wrap items-center gap-3 rounded-2xl border border-[#cfe9db] bg-[#f3faf6] px-[18px] py-3.5"
      role="status"
      data-testid="hub-mcp-banner"
      data-tone="built_in"
    >
      <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[11px] bg-[#e1f3e9] text-[#177a53]">
        <Components.glyph name="lock" size={18} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("This MCP is built in")}
        </div>
        <div class="mt-[3px] text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
          {gettext(
            "It comes with the site, so nothing of it is changed on this page. Its tools and its people come from code and from each person's permissions. To limit who uses it, make an MCP of your own."
          )}
        </div>
      </div>
    </section>
    """
  end

  def banner(%{view: %{closed?: true}} = assigns) do
    ~H"""
    <section
      class="flex flex-wrap items-center gap-3 rounded-2xl border border-[#e4e2dc] bg-[#f6f5f2] px-[18px] py-3.5"
      role="status"
      data-testid="hub-mcp-banner"
      data-tone="closed"
    >
      <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[11px] bg-[#ebeae5] text-[#5c5a54]">
        <Components.glyph name="lock" size={18} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("Closed by a master")}
        </div>
        <div class="mt-[3px] text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
          {gettext(
            "A master closed this site to MCPs without sign-in, so its address answers 404 to everyone. Nothing here turns it back on: it works again as it was once a master opens the site again."
          )}
        </div>
      </div>
    </section>
    """
  end

  def banner(%{view: %{paused?: true}} = assigns) do
    ~H"""
    <section
      class="flex flex-wrap items-center gap-3 rounded-2xl border border-[#e4e2dc] bg-[#f6f5f2] px-[18px] py-3.5"
      role="status"
      data-testid="hub-mcp-banner"
      data-tone="paused"
    >
      <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[11px] bg-[#ebeae5] text-[#5c5a54]">
        <Components.glyph name="pause" size={18} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("Paused")}
        </div>
        <div class="mt-[3px] text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
          {gettext(
            "Its address answers 404 and its keys wait. Resumed, they work again as they were."
          )}
        </div>
      </div>
    </section>
    """
  end

  def banner(assigns) do
    assigns = assign(assigns, :gone, McpPage.gone(assigns.view))

    ~H"""
    <section
      :if={@gone > 0}
      class="flex flex-wrap items-center gap-3 rounded-2xl border border-[#f0e1b8] bg-[#fffdf6] px-[18px] py-3.5"
      role="status"
      data-testid="hub-mcp-banner"
      data-tone="gone"
      data-gone={@gone}
    >
      <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[11px] bg-[#fbf0e3] text-[#8a5a00]">
        <Components.glyph name="warn" size={18} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext(
            ".input {$count :number}\n.match $count\none {{1 of its tools is not on this site now}}\n* {{{$count} of its tools are not on this site now}}",
            count: @gone
          )}
        </div>
        <div class="mt-[3px] text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
          {gettext(
            "An extension was stopped or a server was removed. Nothing fails: the tool is simply not offered. Edit the MCP to take it off the list."
          )}
        </div>
      </div>
      <Components.action_button :if={@manage?} phx-click="head_edit" data-testid="hub-mcp-banner-edit">
        {gettext("Edit the MCP")}
      </Components.action_button>
    </section>
    """
  end

  attr(:view, :map, required: true)

  @doc "The four numbers under the head."
  def tiles(assigns) do
    view = assigns.view

    assigns =
      assigns
      |> assign(:risks, McpPage.risks(view))
      |> assign(:people, people_number(view))

    ~H"""
    <div class="grid grid-cols-4 gap-3.5 max-[980px]:grid-cols-2" data-testid="hub-mcp-numbers">
      <Components.stat_tile
        label={gettext("Tools")}
        value={length(@view.tools)}
        note={
          gettext("{$reads} read, {$changes} change · {$mode}",
            reads: @risks.reads,
            changes: @risks.changes,
            mode: mode_text(@view)
          )
        }
        testid="hub-mcp-number-tools"
      />
      <Components.stat_tile
        label={gettext("People")}
        value={@people || "—"}
        note={
          (@view.access == :people && gettext("on its list")) ||
            gettext("with a key or a sign-in")
        }
        testid="hub-mcp-number-people"
      />
      <Components.stat_tile
        label={gettext("Keys and sign-ins")}
        value={@view.numbers.keys || "—"}
        note={gettext("live now")}
        testid="hub-mcp-number-keys"
      />
      <Components.stat_tile
        label={gettext("Calls today")}
        value={@view.numbers.calls || "—"}
        note={
          (@view.access == :open && gettext("by anyone, no key needed")) ||
            gettext("across its keys")
        }
        testid="hub-mcp-number-calls"
      />
    </div>
    """
  end

  defp people_number(%{access: :people, listed: listed}) when is_integer(listed), do: listed
  defp people_number(%{numbers: %{people: people}}), do: people

  defp mode_text(view) do
    case mode(view) do
      :full -> gettext("seen at once")
      :search -> gettext("found by search")
    end
  end

  ## People

  @doc "The People tab: the list of an MCP of listed people, else who uses it."
  def people(%{record: %{access: :people, record: %HubMcp{}}} = assigns) do
    assigns =
      assigns
      |> assign(:manage?, McpWindow.manage?(assigns.context.actor))
      |> assign(:resource, MishkaAutomation.HubMcpPerson)

    ~H"""
    <section class={card()} data-testid="hub-mcp-people">
      <.card_head
        title={gettext("The people on its list")}
        sub={
          gettext(
            "Only they, and a master, get a key or may approve an agent on this MCP. A person off the list stops on the next call."
          )
        }
      >
        <Components.action_button
          :if={@manage?}
          phx-click="hub_mcp_people_add"
          data-testid="hub-mcp-people-add"
        >
          {gettext("Add people")}
        </Components.action_button>
      </.card_head>
      <.live_component
        module={MishkaGervaz.Table.Web.Live}
        id="hub-mcp-people-table"
        resource={@resource}
        current_user={@context.actor}
        fixed_filters={%{mcp: @record.record.id}}
      />
      <div class="px-5 py-[11px] text-[11.5px] font-medium text-[#6f6d68]">
        {gettext(
          "A listed person who is not staff only reads, and only while \"Site users may connect agents\" is on for the site."
        )}
      </div>
    </section>
    """
  end

  def people(assigns) do
    ~H"""
    <.live_component
      module={MishkaAutomationWeb.Hub.McpUsers}
      id="hub-mcp-users"
      record={@record}
      context={@context}
    />
    """
  end

  ## Keys, calls

  @doc "The Keys and sign-ins tab: the hub's live clients kept to this MCP, with New key."
  def keys(assigns) do
    assigns = assign(assigns, :resource, MishkaAutomation.HubClient)

    ~H"""
    <section class={card()} data-testid="hub-mcp-keys-tab">
      <.card_head
        title={gettext("Keys and sign-ins on it")}
        sub={
          gettext(
            "A key is made here for a person. A browser sign-in is a person proving who they are. Both reach this address only."
          )
        }
      >
        <Components.action_button
          :if={!@record.paused? and is_binary(@record.site_id)}
          phx-click="head_new_key"
          data-testid="hub-mcp-new-key"
        >
          {gettext("New key")}
        </Components.action_button>
      </.card_head>
      <div class="px-5 pb-3">
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id="hub-mcp-clients"
          resource={@resource}
          current_user={@context.actor}
          fixed_filters={%{group: @record.key}}
        />
      </div>
      <div class="px-5 py-[11px] text-[11.5px] font-medium text-[#6f6d68]">
        {gettext(
          "A key ends by itself after 6 months at the latest. Taking a person off the list, or removing the MCP, ends theirs on the next call."
        )}
      </div>
    </section>
    """
  end

  @doc "The Calls tab: the hub's live call log kept to this MCP."
  def calls(assigns) do
    assigns = assign(assigns, :resource, MishkaAutomation.HubCall)

    ~H"""
    <Components.dark_block
      tag="section"
      class="rounded-2xl px-5 py-[18px] text-white"
      data-testid="hub-mcp-calls-tab"
    >
      <h2 class="m-0 text-[13px] font-bold text-white">{gettext("Its calls")}</h2>
      <p class="m-0 mt-1 text-[11.5px] font-medium text-[#b3b0a8]">
        {gettext("Every call through this address, as it happens. The log keeps {$days} days.",
          days: HubCall.keep_days()
        )}
      </p>
      <div class="mt-3">
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id="hub-mcp-calls"
          resource={@resource}
          current_user={@context.actor}
          fixed_filters={%{group: @record.key}}
        />
      </div>
    </Components.dark_block>
    """
  end

  ## Connect

  @doc "The Connect tab: its address and each agent's setup."
  def connect(assigns) do
    view = assigns.record
    origin = assigns.context[:origin] || ""
    known? = origin != ""
    address = Facts.address(origin, view.path)
    name = MishkaAutomation.Hub.Connect.client_name(view.site_id, view.path)
    shown = if known?, do: address, else: gettext("Pick a site to see its address")

    assigns =
      assigns
      |> assign(:address, address)
      |> assign(:name, name)
      |> assign(:known?, known?)
      |> assign(:ways, if(view.access == :open, do: [:open], else: [:browser, :key]))
      |> assign(
        :rows,
        Enum.reject(
          [
            {"address", gettext("Address"), shown},
            {"name", gettext("Name in a client"), name},
            {"scope", gettext("Sign-in scope"), "mcp:" <> view.key},
            {"access", gettext("Who may use it"), access_words(view)},
            {"sees", gettext("The agent sees"), sees(view)},
            {"servers", gettext("Servers in it"), servers(view.tools)}
          ],
          # An open MCP has no sign-in, so no scope.
          &(view.access == :open and elem(&1, 0) == "scope")
        )
      )

    ~H"""
    <div class="flex flex-col gap-3.5" data-testid="hub-mcp-connect">
      <section class={card()}>
        <.card_head
          title={gettext("The address")}
          sub={
            gettext(
              "One address for this MCP. An agent that has it sees this MCP's tools, cut to what its person may use."
            )
          }
        >
          <Components.action_button
            :if={@known?}
            phx-click={LivePage.copy(@address)}
            data-testid="hub-mcp-connect-copy"
          >
            {gettext("Copy the address")}
          </Components.action_button>
        </.card_head>
        <div class="px-5 pb-3">
          <div
            :for={{key, label, value} <- @rows}
            class="flex flex-wrap items-center justify-between gap-2 border-t border-[#f0efea] py-2.5"
            data-testid="hub-mcp-connect-row"
            data-row={key}
            data-known={key == "address" && to_string(@known?)}
          >
            <span class="text-xs font-medium text-[#6f6d68]">{label}</span>
            <span class={[
              "text-[12.5px] font-semibold text-[#17161a] [overflow-wrap:anywhere]",
              (key in ~w(name scope) or (key == "address" and @known?)) &&
                Components.mono_font()
            ]}>
              {value}
              <MishkaAutomationWeb.Hub.Cells.master_site :if={
                key == "address" and is_nil(@record.site_id)
              } />
            </span>
          </div>
        </div>
      </section>
      <.live_component
        :if={@known?}
        module={Connect}
        id="hub-mcp-connect-lines"
        address={@address}
        name={@name}
        ways={@ways}
        registration?={@context[:registration?] != false}
      />
    </div>
    """
  end

  defp access_words(%{access: :everyone, site_id: site_id} = view) do
    case (is_binary(site_id) and view.group) &&
           MishkaAutomation.Hub.Settings.open_to_site_users?(site_id, view.group) do
      true ->
        gettext(
          "Every signed-in person of the site, for their own things, and its staff and masters."
        )

      _closed ->
        gettext(
          "People who work in this site's admin, and masters. Site users may not until the site lets them, in Settings, Limits."
        )
    end
  end

  defp access_words(%{access: :open}),
    do:
      gettext(
        "Anyone, with no key and no sign-in: only the tools opened to anyone, read only, within its limits a minute."
      )

  defp access_words(%{built_in?: true}),
    do: gettext("People who work in this site's admin, and masters.")

  defp access_words(%{access: :people}), do: gettext("Only the people I list, and masters.")
  defp access_words(_staff), do: gettext("People who work in this site's admin, and masters.")

  defp sees(view) do
    count = length(view.tools)

    case mode(view) do
      :full ->
        gettext(
          ".input {$count :number}\n.match $count\none {{its 1 tool at once}}\n* {{all {$count} tools at once}}",
          count: count
        )

      :search ->
        door = Facts.door()

        given = [count: length(door), names: Enum.join(door, ", "), tools: count]

        case ToolVectors.found_by(view.site_id) do
          :meaning ->
            gettext(
              "{$count} fixed tools ({$names}), and it searches the {$tools} by words and by meaning",
              given
            )

          :words ->
            gettext(
              "{$count} fixed tools ({$names}), and it searches the {$tools} by words",
              given
            )
        end
    end
  end

  defp mode(%{group: %{mode: mode}}), do: mode
  defp mode(%{tools: tools}), do: HubMcp.mode(tools)

  # The servers its tools come from, the most tools first.
  defp servers([]), do: gettext("None on this site now")

  defp servers(tools) do
    tools
    |> Enum.frequencies_by(&(&1.source || gettext("Other")))
    |> Enum.sort_by(fn {name, count} -> {-count, name} end)
    |> Enum.map_join(", ", fn {name, count} -> "#{name} #{Localized.number(count)}" end)
  end

  attr(:title, :string, required: true)
  attr(:sub, :string, default: nil)
  slot(:inner_block)

  @doc "The head of a tab's card: its title and sentence, a button on the right."
  def card_head(assigns) do
    ~H"""
    <div class="flex flex-wrap items-start justify-between gap-3 px-5 pt-[18px] pb-3">
      <div class="min-w-0">
        <h2 class={["m-0 text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
          {@title}
        </h2>
        <p :if={@sub} class="m-0 mt-0.5 text-xs font-medium text-[#6f6d68]">{@sub}</p>
      </div>
      {render_slot(@inner_block)}
    </div>
    """
  end
end
