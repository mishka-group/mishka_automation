# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.Sections do
  @moduledoc """
  The MCP hub page's own sections (#181, design board Hub), each a `:panel` part of
  `automation.hub` (`MishkaAutomation.Hooks.HubPage`) drawn with the page's facts as `record` (an
  `Phoenix.LiveView.AsyncResult` of `MishkaAutomation.Hub.Page.Facts.read/2`) and its `context`
  (`%{actor:, site_id:, origin:, servers:, live_held:}`). A press sends the page an event
  (`hub_mcp_new`, `hub_servers_view`, `hub_call_open`, `hub_more`), so a section draws and the
  page decides.

  Every number is counted: the tools and servers from the catalogue, the calls from the call log
  (`MishkaAutomation.Hub.Numbers`), the clients and the outside servers from their rows (the
  Outside servers are `MishkaAutomation.HubServer`'s live `:hub_servers` table).

  ## Test ids

  `hub-address` (with `hub-address-url` (`data-known`: false while the site's address is not
  known, when it says "Pick a site to see its address"), `hub-address-copy`, `hub-address-health` (`data-answer`,
  `data-servers`; "Not reachable" with `data-answer` 0 on a site without the hub, the context's
  `closed`), the agent picker and its lines (`MishkaAutomationWeb.Hub.Connect`),
  `hub-number-<tools|calls|clients|asked>`), `hub-clients` (with `hub-clients-all`, the link to the Clients page),
  `hub-mcps` (with `hub-mcp-new`, `hub-groups-scope` (`data-scope` `site` or `all`), `hub-groups`
  and its cards, each `hub-group-<key>` (`data-state` `on` or `off`) with `hub-group-open` (the
  link to its page), `hub-group-mode` (`data-mode` `search` or `full`), `hub-group-footer` (the row of its numbers and its button),
  `hub-group-numbers` (`data-people`, `data-calls`) or
  `hub-group-pick-site` on All sites or `hub-group-off-note`, `hub-group-off`, and for the hub's
  manage area `hub-group-turn-off` or `hub-group-turn-on` and `hub-group-built-in-note`), and
  `hub-mcps-made`, the "Made here" table
  of `MishkaAutomationWeb.Templates.HubMcpRows`), `hub-servers` (with `hub-servers-view`, each
  `hub-server-row`, `hub-servers-outside` with the table's `hub-outside-row`s), `hub-workflows`
  (each `hub-workflow-tool`), `hub-calls` (with `hub-calls-state`, `hub-calls-asked`).

  ## Before the facts are read

  The facts are read after the first paint, so until they are the sections that draw them show
  skeletons (`mk-skel`, `mk-late`) and no number: `hub-groups-skeleton`, `hub-servers-skeleton`
  (no counts, no Outside table, so no "No outside server yet") and each `hub-workflows-skeleton`;
  the banner of a server that does not answer waits for them too.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Page.{Agent, Facts}
  alias MishkaAutomation.{HubCall, HubClient, HubServer, HubSiteRule}
  alias MishkaAutomation.SiteClock
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Hub.{McpWindow, ServerCells}
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.LivePage
  alias Phoenix.LiveView.JS

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
  @dark "rounded-2xl text-white"

  ## The address card

  @doc """
  The dark card with the hub's address, the command, three steps and four numbers. The second step
  follows the way picked in the setup above it (`data-way` of `MishkaAutomationWeb.Hub.Connect`):
  sign in through the browser, or keep a key; the other one is not displayed. On a site
  without the hub (`context.closed`) it has no command, no steps and no tool total, since no agent
  can reach the address.
  """
  def address(assigns) do
    facts = (assigns.record.ok? && assigns.record.result) || nil
    origin = assigns.context[:origin] || ""
    url = Facts.address(origin)

    assigns =
      assigns
      |> assign(:facts, facts)
      |> assign(:url, url)
      |> assign(:health, health(facts, assigns.context[:closed]))
      |> assign(:steps, steps())
      |> assign(:one_site?, is_binary(assigns.context[:site_id]))
      |> assign(:known?, origin != "")
      |> assign(:closed?, not is_nil(assigns.context[:closed]))

    ~H"""
    <Components.dark_block
      tag="section"
      class={[dark(), "group/address flex flex-col p-[22px]"]}
      aria-labelledby="hub-address-title"
      data-testid="hub-address"
    >
      <div
        id="hub-address-title"
        class="text-[10px] font-bold uppercase tracking-[0.12em] text-[#a8a5a0]"
      >
        {gettext("Your hub address")}
      </div>
      <div class="mt-2 flex flex-wrap items-center gap-x-2.5 gap-y-2">
        <span
          class={[
            Components.mono_font(),
            "min-w-0 text-[17px] font-semibold text-white [overflow-wrap:normal]"
          ]}
          data-testid="hub-address-url"
          data-known={to_string(@known?)}
        >
          {(@known? && breakable(@url)) || gettext("Pick a site to see its address")}
        </span>
        <MishkaAutomationWeb.Hub.Cells.master_site :if={!@one_site?} dark />
        <span
          :if={@health}
          class={[
            "inline-flex flex-none items-center gap-1.5 whitespace-nowrap rounded-full px-2.5 py-1 text-[11px] font-bold",
            (@health.all? && "bg-[rgba(79,211,159,0.16)] text-[#4fd39f]") ||
              "bg-[rgba(240,180,83,0.16)] text-[#f0b453]"
          ]}
          data-testid="hub-address-health"
          data-answer={@health.answer}
          data-servers={@health.servers}
        >
          <span class={[
            "mk-blink h-1.5 w-1.5 rounded-full",
            (@health.all? && "bg-[#4fd39f]") || "bg-[#f0b453]"
          ]}></span>
          {(@health.closed? && gettext("Not reachable: Automation is not on")) ||
            gettext("{$answer} of {$servers} servers answer",
              answer: @health.answer,
              servers: @health.servers
            )}
        </span>
        <button
          :if={@known?}
          type="button"
          phx-click={LivePage.copy(@url)}
          class="mk-btn ml-auto inline-flex flex-none cursor-pointer items-center gap-1.5 rounded-lg border border-white/20 bg-transparent px-2.5 py-1 text-[11.5px] font-bold text-white max-[640px]:min-h-11"
          data-testid="hub-address-copy"
        >
          <Components.glyph name="copy" size={12} />
          {gettext("Copy")}
        </button>
      </div>
      <div :if={@known? and not @closed?} class="mt-3">
        <.live_component
          module={MishkaAutomationWeb.Hub.Connect}
          id="hub-address-connect"
          look={:dark}
          address={@url}
          name={MishkaAutomation.Hub.Connect.client_name(@context[:site_id], "all")}
          registration?={@context[:registration?] != false}
          more="hub_coding"
        />
      </div>
      <div :if={not @closed?} class="mt-4 grid grid-cols-3 gap-2.5 max-[980px]:grid-cols-1">
        <div
          :for={step <- @steps}
          class={[
            "rounded-xl border border-[#2c2a31] bg-[#1f1e24] px-3 py-[11px]",
            step_shown(step.way)
          ]}
          data-testid="hub-step"
          data-step-way={step.way}
        >
          <div class="flex items-center gap-2">
            <span class="flex h-5 w-5 flex-none items-center justify-center rounded-full bg-[#34323b] text-[10.5px] font-extrabold text-[#a5a1ff]">
              {step.n}
            </span>
            <span class="text-[12.5px] font-bold text-white">{step.title}</span>
          </div>
          <div class="mt-[5px] text-[11.5px] font-medium leading-[1.5] text-[#b3b0a8]">
            {step.text}
          </div>
        </div>
      </div>
      <div class="mt-auto grid grid-cols-4 pt-[18px] max-[640px]:grid-cols-2 max-[640px]:gap-y-3">
        <.number
          key="tools"
          label={gettext("Tools")}
          value={@facts && not @closed? && @facts.tools}
          note={
            @facts && not @closed? &&
              gettext(
                ".input {$count :number}\n.match $count\none {{from 1 source}}\n* {{from {$count} sources}}",
                count: @facts.sources
              )
          }
          tone="text-[#a5a1ff]"
        />
        <.number
          key="calls"
          label={gettext("Calls today")}
          value={@facts && @facts.numbers.calls}
          note={@facts && calls_note(@facts)}
          tone="text-[#4fd39f]"
        />
        <.number
          key="clients"
          label={gettext("Clients")}
          value={@facts && @facts.connected}
          note={(@one_site? && gettext("connected now")) || gettext("connected now, every site")}
          tone="text-[#a5a1ff]"
        />
        <.number
          key="asked"
          label={gettext("Asked a person")}
          value={@facts && @facts.numbers.asked}
          note={gettext("today, before a tool ran")}
          tone="text-[#f0b453]"
        />
      </div>
    </Components.dark_block>
    """
  end

  attr(:key, :string, required: true)
  attr(:label, :string, required: true)
  attr(:value, :any, required: true)
  attr(:note, :string, default: nil)
  attr(:tone, :string, required: true)

  defp number(assigns) do
    ~H"""
    <div class="pr-3" data-testid={"hub-number-" <> @key}>
      <div class="text-[10px] font-bold uppercase tracking-[0.1em] text-[#a8a5a0]">{@label}</div>
      <div class={[
        "mt-[5px] h-[27px] overflow-hidden text-2xl font-semibold text-white",
        Components.space_font()
      ]}>
        <span :if={is_integer(@value)} class="mk-tick inline-block">{Localized.number(@value)}</span>
        <span :if={!is_integer(@value)} class="text-[#6f6d68]">—</span>
      </div>
      <div :if={@note} class={["mt-[3px] text-[11px] font-semibold", @tone]}>{@note}</div>
    </div>
    """
  end

  # The address with a soft break after every slash, so a narrow screen splits it at a slash and
  # never in the middle of a word.
  defp breakable(url) do
    url
    |> String.split("/")
    |> Enum.map(&Phoenix.HTML.html_escape/1)
    |> Enum.intersperse({:safe, "/<wbr>"})
  end

  defp calls_note(%{numbers: %{calls: 0}}), do: gettext("none yet")

  defp calls_note(%{numbers: %{calls: calls, answered: answered}}),
    do: gettext("{$share}% answered", share: div(answered * 100, calls))

  # How many servers behind the hub answer: the inside ones always do, an outside one unless it
  # is unreachable. Nil before the facts are read.
  defp health(nil, _closed), do: nil

  defp health(facts, nil) do
    servers = length(facts.server_rows) + facts.outside
    answer = servers - length(facts.unreachable)
    %{servers: servers, answer: answer, all?: answer == servers, closed?: false}
  end

  # A site without the hub: its door answers 404, so no server answers an agent there.
  defp health(facts, _closed),
    do: %{
      servers: length(facts.server_rows) + facts.outside,
      answer: 0,
      all?: false,
      closed?: true
    }

  defp step_shown(:any), do: nil
  defp step_shown(:browser), do: "group-has-[[data-way=key]]/address:hidden"
  defp step_shown(:key), do: "hidden group-has-[[data-way=key]]/address:block"

  defp steps do
    [
      %{
        n: "1",
        way: :any,
        title: gettext("Add the address"),
        text: gettext("Run the command on your machine, or paste the address into your agent.")
      },
      %{
        n: "2",
        way: :browser,
        title: gettext("Sign in once"),
        text:
          gettext(
            "A browser opens. You sign in to this site and allow the agent, which then acts as you. It only reads unless you pick \"Also change things\" there. A script uses an access key instead."
          )
      },
      %{
        n: "2",
        way: :key,
        title: gettext("Give it a key"),
        text:
          gettext(
            "Make one with \"New access key\" on this page, and set it as {$variable} where the agent starts. No browser opens; the agent acts as you.",
            variable: MishkaAutomation.Hub.Connect.key_variable()
          )
      },
      %{
        n: "3",
        way: :any,
        title: gettext("Ask it something"),
        text: gettext("Try: list my workflows. It sees only what you may see.")
      }
    ]
  end

  ## Clients

  @doc """
  The Clients card, as the design draws it: the tabs Connected now and All, each with its count
  (the page's facts, counted by the Clients table's own read), and at most eight clients of the
  picked tab (`context.clients`, `"connected"` or `"all"`), each opening One client. Connected
  now holds the clients that called in the last minutes; All the ones that still work first (not
  revoked, not ended), then the rest, each the most recently used first. Under them, "See all N
  clients" opens the Clients page with the same filter, at the card's foot: the page's rows
  of cards stretch (`items-stretch`), so the card ends level with the one beside it on a wide
  screen, with no inner scrollbar; on a phone the cards stack.
  """
  def clients(assigns) do
    facts = (assigns.record.ok? && assigns.record.result) || nil
    view = assigns.context[:clients] || "connected"
    counts = facts && facts.clients

    assigns =
      assigns
      |> assign(:view, view)
      |> assign(:shown, shown_count(counts, view))
      |> assign(:options, client_options(counts))
      |> assign(:fixed, client_filters(view))
      |> assign(:link, client_link(view))
      |> assign(:resource, HubClient)
      |> assign(:table_id, clients_table(view))

    ~H"""
    <section
      class={[card(), "flex min-w-0 flex-col p-5"]}
      aria-labelledby="hub-clients-title"
      data-testid="hub-clients"
    >
      <div class="flex flex-wrap items-start justify-between gap-2.5">
        <div class="min-w-0">
          <h2
            id="hub-clients-title"
            class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}
          >
            {gettext("Clients")}
          </h2>
          <p class="m-0 text-xs font-medium text-[#6f6d68]">
            {gettext(
              "Each client acts as a person, with at most that person's permissions. Press one to open it."
            )}
          </p>
        </div>
        <Components.segmented
          options={@options}
          value={@view}
          event="hub_clients_view"
          param="view"
          label={gettext("Which clients")}
          testid="hub-clients-view"
        />
      </div>
      <div class="mt-3">
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={@table_id}
          resource={@resource}
          current_user={@context.actor}
          fixed_filters={@fixed}
        />
      </div>
      <.link
        :if={is_integer(@shown) and @shown > 0}
        navigate={@link}
        class="mt-auto inline-block self-start pt-3 text-xs font-extrabold text-[#4f4bcc] no-underline max-[640px]:inline-flex max-[640px]:min-h-11 max-[640px]:items-center"
        data-testid="hub-clients-all"
      >
        {client_link_text(@view, @shown)}
      </.link>
    </section>
    """
  end

  defp client_options(counts) do
    [
      %{value: "connected", label: gettext("Connected now"), count: counts && counts.connected},
      %{value: "all", label: gettext("All"), count: counts && counts.all}
    ]
  end

  defp shown_count(nil, _view), do: nil
  defp shown_count(counts, "connected"), do: counts.connected
  defp shown_count(counts, _all), do: counts.all

  defp client_link("connected"), do: Routes.hub_clients_path(state: "connected")
  defp client_link(_all), do: Routes.hub_clients_path()

  defp client_filters("connected"), do: %{first: "8", state: "connected"}
  defp client_filters(_all), do: %{first: "8"}

  defp client_link_text("connected", count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{See the 1 client connected now}}\n* {{See all {$count} clients connected now}}",
        count: count
      )

  defp client_link_text(_all, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{See the 1 client}}\n* {{See all {$count} clients}}",
        count: count
      )

  @doc """
  The id of the Clients card's table on the tab `view` (`"connected"` or `"all"`), which the hub
  page reads again when a client changes: each tab is its own table, so a switch reads it fresh.
  """
  @spec clients_table(String.t()) :: String.t()
  def clients_table("connected"), do: "hub-clients-connected"
  def clients_table(_all), do: "hub-clients-latest"

  ## Tool groups

  @doc """
  MCPs (#188): the built-in ones as cards, each with the people on its live keys and sign-ins and
  its calls today (`context.mcp_numbers`, an `AsyncResult` of
  `MishkaAutomation.Hub.Numbers.by_group/3`), pressed to open its page; then "Made here", the
  live table of the MCPs the site's admins made (`MishkaAutomation.HubMcp`'s `:hub_mcps`), with
  New MCP for the hub's manage area (`context.manage?`); on a site without the hub
  (`context.closed`) the cards stay, read only, with no New MCP and no Turn off. A line under the title says whose tools
  the cards count: the site's, or every site's for a master on All sites (`context.site_id` nil),
  so a count that changes when a site is picked reads as it should. On All sites a card's people
  and calls are every site's together.

  A card says in one word how an agent gets its tools: Search (the agent finds them) or Full list
  (every tool sent at once), as `tools/list` really hands them. For the hub's manage area a card has Turn off (the page's
  `hub_group_ask_off`) or, turned off, Turn on (`hub_group_on`): an off card stays, muted and
  "Off", so it can be turned on again (#198, ADR 0028). The card of the MCP new keys start on has
  a line in place of Turn off, as it stays on. A built-in MCP has no Delete.

  Each card is three rows of the cards' grid (`grid-rows-subgrid`): what it holds, the footer
  (its numbers and its button, as tall with a button as without) and the note under it, so the
  dividers of a row of cards line up whatever their text or buttons.
  """
  def mcps(assigns) do
    groups = (assigns.record.ok? && assigns.record.result.groups) || []

    assigns =
      assigns
      |> assign(:groups, groups)
      |> assign(:numbers, numbers_of(assigns.context[:mcp_numbers]))
      |> assign(:manage?, assigns.context[:manage?] == true and is_nil(assigns.context[:closed]))
      |> assign(:makes?, assigns.context[:manage?] == true and is_nil(assigns.context[:closed]))
      |> assign(:all_sites?, is_nil(assigns.context[:site_id]))
      |> assign(:resource, MishkaAutomation.HubMcp)

    ~H"""
    <section class="flex flex-col gap-3.5" aria-labelledby="hub-mcps-title" data-testid="hub-mcps">
      <div class="flex flex-wrap items-end justify-between gap-3">
        <div class="min-w-0 max-w-[640px]">
          <h2
            id="hub-mcps-title"
            class={["m-0 text-[15px] font-semibold text-[#17161a]", Components.space_font()]}
          >
            {gettext("MCPs")}
          </h2>
          <p class="m-0 mt-0.5 text-xs font-medium text-[#6f6d68]">
            {gettext(
              "One address for each set of tools. The built in ones come with the site. Make your own with the tools you pick and the people who may use it. Press one to open it."
            )}
          </p>
          <p
            class="m-0 mt-1 text-[11.5px] font-medium text-[#8a877f]"
            data-testid="hub-groups-scope"
            data-scope={(@all_sites? && "all") || "site"}
          >
            {(@all_sites? &&
                gettext(
                  "Each count is the tools at least one site offers. Pick a site to see what it offers."
                )) ||
              gettext("Each count is the tools this site offers, from its installed extensions.")}
          </p>
        </div>
        <Components.action_button
          :if={@makes?}
          variant={:primary}
          icon="plus"
          phx-click="hub_mcp_new"
          class="max-[640px]:h-11 phx-click-loading:cursor-wait phx-click-loading:opacity-60"
          data-testid="hub-mcp-new"
        >
          {gettext("New MCP")}
        </Components.action_button>
      </div>
      <div
        :if={!@record.ok? and @record.loading}
        class="mk-late grid grid-cols-[repeat(auto-fit,minmax(min(100%,17.5rem),1fr))] gap-3.5"
        aria-busy="true"
        aria-label={gettext("Loading")}
        data-testid="hub-groups-skeleton"
      >
        <div :for={_ <- 1..5} class="mk-skel h-[190px] rounded-2xl"></div>
      </div>
      <div
        :if={@record.ok?}
        class="grid grid-cols-[repeat(auto-fit,minmax(min(100%,17.5rem),1fr))] gap-3.5"
        data-testid="hub-groups"
      >
        <div
          :for={group <- @groups}
          class={[
            card(),
            "mk-card relative row-span-3 grid grid-rows-subgrid gap-0 p-4 text-left text-[#1b1a18] has-[a:focus-visible]:ring-2 has-[a:focus-visible]:ring-[#c3c1f0]",
            group.off? && "bg-[#faf9f6] opacity-75"
          ]}
          data-testid={"hub-group-" <> group.key}
          data-state={(group.off? && "off") || "on"}
        >
          <.link
            navigate={Routes.hub_mcp_path(group.key)}
            class="flex flex-col text-[#1b1a18] no-underline outline-none after:absolute after:inset-0 after:rounded-2xl after:content-['']"
            data-testid="hub-group-open"
          >
            <span class="flex items-center justify-between gap-2">
              <span class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
                {group.label}
              </span>
              <span
                :if={group.off?}
                class="flex-none rounded-[7px] bg-[#ecebe6] px-2 py-0.5 text-[11px] font-bold whitespace-nowrap text-[#5c5a54]"
                data-testid="hub-group-off"
              >
                {gettext("Off")}
              </span>
              <span
                :if={!group.off?}
                class="flex-none rounded-[7px] bg-[#f2f1ec] px-2 py-0.5 text-[11px] font-bold whitespace-nowrap text-[#5c5a54]"
                data-testid="hub-group-tools"
                data-count={group.tools}
              >
                {gettext(
                  ".input {$count :number}\n.match $count\none {{1 tool}}\n* {{{$count} tools}}",
                  count: group.tools
                )}
              </span>
            </span>
            <span class={[Components.mono_font(), "mt-1 block text-[11.5px] text-[#6f6d68]"]}>
              /mcp/{group.path} · {gettext("built in")}
            </span>
            <span
              class="mt-3 inline-flex w-fit items-center gap-1.5 rounded-[7px] bg-[#f2f1ec] px-2 py-0.5 text-[11.5px] font-bold text-[#3a382f]"
              title={mode_note(group.mode)}
              data-testid="hub-group-mode"
              data-mode={group.mode}
            >
              <span class={[
                "h-2 w-2 rounded-full",
                (group.mode == :search && "bg-[#4fd39f]") || "bg-[#b9b6f2]"
              ]}></span>
              {mode_text(group.mode)}
            </span>
            <span :if={group.summary} class="mt-2.5 block text-xs font-medium text-[#6f6d68]">
              {group.summary}
            </span>
          </.link>
          <span class="relative z-[1] mt-3 block border-t border-[#f0efea] pt-3">
            <span
              class="flex min-h-8 flex-wrap items-center gap-2 text-xs font-semibold text-[#3a382f] max-[640px]:min-h-11"
              data-testid="hub-group-footer"
            >
              <.mcp_numbers
                numbers={@numbers}
                key={group.key}
                all_sites?={@all_sites?}
                off?={group.off?}
              />
              <button
                :if={@manage? and not group.off? and not group.starts_keys?}
                type="button"
                phx-click="hub_group_ask_off"
                phx-value-key={group.key}
                class="mk-b2 ml-auto inline-flex h-8 cursor-pointer items-center rounded-[9px] border border-[#ecebe6] bg-white px-3 text-[12px] font-bold text-[#a23a52] max-[640px]:h-11"
                data-testid="hub-group-turn-off"
              >
                {gettext("Turn off")}
              </button>
              <button
                :if={@manage? and group.off?}
                type="button"
                phx-click="hub_group_on"
                phx-value-key={group.key}
                phx-disable-with={gettext("Turning on…")}
                class="mk-b2 ml-auto inline-flex h-8 cursor-pointer items-center rounded-[9px] border border-[#ecebe6] bg-white px-3 text-[12px] font-bold text-[#177a53] max-[640px]:h-11"
                data-testid="hub-group-turn-on"
              >
                {gettext("Turn on")}
              </button>
            </span>
          </span>
          <span
            :if={@manage? and group.starts_keys? and not group.off?}
            class="relative z-[1] mt-2 block text-[11px] font-medium text-[#8a877f]"
            data-testid="hub-group-stays-on"
          >
            {gettext("Built in, and new keys start on it, so it stays on.")}
          </span>
          <span
            :if={@manage? and not (group.starts_keys? and not group.off?)}
            class="relative z-[1] mt-2 block text-[11px] font-medium text-[#8a877f]"
            data-testid="hub-group-built-in-note"
          >
            {gettext("Built in, so it comes with the site: turned off, never deleted.")}
          </span>
        </div>
      </div>
      <div class={card()} data-testid="hub-mcps-made">
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={mcps_table()}
          resource={@resource}
          current_user={@context.actor}
        />
      </div>
    </section>
    """
  end

  @doc "The id of the hub page's \"Made here\" table."
  @spec mcps_table() :: String.t()
  def mcps_table, do: "hub-mcps-table"

  defp numbers_of(%Phoenix.LiveView.AsyncResult{ok?: true, result: numbers}), do: numbers
  defp numbers_of(_unread), do: nil

  attr(:numbers, :map, default: nil)
  attr(:key, :string, required: true)
  attr(:all_sites?, :boolean, default: false)
  attr(:off?, :boolean, default: false)

  defp mcp_numbers(%{off?: true} = assigns) do
    ~H"""
    <span class="text-[#8a877f]" data-testid="hub-group-off-note">
      {(@all_sites? &&
          gettext("Off on every site that does not set its own: its address answers 404.")) ||
        gettext("Off on this site: its address answers 404 and its keys wait.")}
    </span>
    """
  end

  defp mcp_numbers(%{numbers: nil} = assigns) do
    ~H"""
    <span class="mk-skel h-3 w-[120px] rounded-md" data-testid="hub-group-numbers-skeleton"></span>
    """
  end

  defp mcp_numbers(assigns) do
    assigns = assign(assigns, :one, Map.get(assigns.numbers, assigns.key, %{people: 0, calls: 0}))

    ~H"""
    <span class={[
      "h-1.5 w-1.5 flex-none rounded-full",
      (@one.people > 0 && "bg-[#2fa36b]") || "bg-[#cfcdc6]"
    ]}></span>
    <span data-testid="hub-group-numbers" data-people={@one.people} data-calls={@one.calls}>
      {gettext(
        ".input {$count :number}\n.match $count\none {{1 person}}\n* {{{$count} people}}",
        count: @one.people
      )} · {gettext(
        ".input {$count :number}\n.match $count\none {{1 call today}}\n* {{{$count} calls today}}",
        count: @one.calls
      )}
    </span>
    """
  end

  @doc """
  How a group's tools reach an agent, in one word: "Search" (the agent finds them) or "Full list"
  (every tool sent at once).
  """
  @spec mode_text(:search | :full) :: String.t()
  def mode_text(:search), do: gettext("Search")
  def mode_text(_full), do: gettext("Full list")

  defp mode_note(:search),
    do: gettext("An agent gets a few fixed tools and finds the rest by search.")

  defp mode_note(_full), do: gettext("Every tool is sent to an agent at once.")

  ## A server that does not answer

  @doc """
  The rose banner of each outside server that does not answer: how many tools are off the hub
  with it and how many workflow steps call them (`waiting`,
  `MishkaAutomation.Hub.Numbers.server_steps/2`), Open the server, Try again now.
  """
  def down(assigns) do
    servers = (assigns.record.ok? && Map.get(assigns.record.result, :unreachable, [])) || []
    assigns = assign(assigns, :servers, Enum.take(servers, 3))

    ~H"""
    <div :if={@servers != []} class="flex flex-col gap-2.5" data-testid="hub-down">
      <section
        :for={server <- @servers}
        role="alert"
        class="mk-in flex flex-wrap items-center gap-3 rounded-2xl border border-[#f0d5dc] bg-[#fdf4f6] px-[18px] py-3.5"
        data-testid="hub-down-banner"
      >
        <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[11px] bg-[#fbe3e8] text-[#a23a52]">
          <Components.glyph name="warn" size={18} />
        </span>
        <div class="min-w-0 flex-[1_1_380px]">
          <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("\"{$name}\" does not answer", name: server.name)}
          </div>
          <div class="mt-[3px] text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
            {down_text(server)}
            <span
              :if={is_map(server[:waiting])}
              data-testid="hub-down-waiting"
              data-steps={server.waiting.steps}
            >
              {waiting_text(server.waiting)}
            </span>
          </div>
        </div>
        <.link
          navigate={Routes.hub_server_path(server.id)}
          class="mk-b2 inline-flex h-10 items-center rounded-[11px] border border-[#f0d5dc] bg-white px-4 text-[13px] font-bold text-[#3a382f] no-underline"
          data-testid="hub-down-open"
        >
          {gettext("Open the server")}
        </.link>
        <button
          type="button"
          phx-click="hub_server_retry"
          phx-value-id={server.id}
          phx-disable-with={gettext("Trying…")}
          class="mk-b2 inline-flex h-10 cursor-pointer items-center rounded-[11px] border border-[#f0d5dc] bg-white px-4 text-[13px] font-bold text-[#3a382f]"
          data-testid="hub-down-retry"
        >
          {gettext("Try again now")}
        </button>
      </section>
    </div>
    """
  end

  @doc "How many workflow steps call a server's tools while it does not answer, in words."
  @spec waiting_text(%{steps: non_neg_integer(), workflows: non_neg_integer()}) :: String.t()
  def waiting_text(%{steps: 0}), do: gettext("No workflow step uses its tools.")

  def waiting_text(%{steps: steps, workflows: workflows}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 step of {$workflows} workflow calls its tools and fails until it answers.}}\n* {{{$count} steps of {$workflows} workflows call its tools and fail until it answers.}}",
        count: steps,
        workflows: workflows
      )

  defp down_text(%{since: %DateTime{} = since} = server) do
    gettext(
      ".input {$count :number}\n.match $count\none {{Unreachable since {$time}. Its 1 tool is off the hub. The hub tries again by itself, and you can try now.}}\n* {{Unreachable since {$time}. Its {$count} tools are off the hub. The hub tries again by itself, and you can try now.}}",
      count: server.tools,
      time: SiteClock.full(since)
    )
  end

  defp down_text(server) do
    gettext(
      ".input {$count :number}\n.match $count\none {{Its 1 tool is off the hub. The hub tries again by itself, and you can try now.}}\n* {{Its {$count} tools are off the hub. The hub tries again by itself, and you can try now.}}",
      count: server.tools
    )
  end

  ## Servers behind the hub

  defp server_facts(%{ok?: true, result: facts}),
    do: {facts.server_rows, facts.tools, Map.get(facts, :outside, 0)}

  defp server_facts(_not_read), do: :not_read

  defp server_options({servers, _tools, outside}) do
    [
      %{value: "all", label: gettext("All"), count: length(servers) + outside},
      %{value: "in", label: gettext("Inside"), count: length(servers)},
      %{value: "out", label: gettext("Outside"), count: outside}
    ]
  end

  defp server_options(:not_read) do
    [
      %{value: "all", label: gettext("All")},
      %{value: "in", label: gettext("Inside")},
      %{value: "out", label: gettext("Outside")}
    ]
  end

  @doc """
  The servers behind the hub: inside (the CMS and its extensions) and outside (#183). Until the
  page's facts are read it draws skeleton rows and no count, and no Outside table, so the card
  never says 0 or "No outside server yet" before it knows.
  """
  def servers(assigns) do
    read = server_facts(assigns.record)
    {servers, tools} = (read == :not_read && {[], nil}) || {elem(read, 0), elem(read, 1)}
    view = assigns.context[:servers] || "all"

    assigns =
      assigns
      |> assign(:read?, read != :not_read)
      |> assign(:rows, (view == "out" && []) || servers)
      |> assign(:view, view)
      |> assign(:tools, tools)
      |> assign(:resource, HubServer)
      |> assign(:options, server_options(read))

    ~H"""
    <section
      class={[card(), "overflow-hidden"]}
      aria-labelledby="hub-servers-title"
      data-testid="hub-servers"
    >
      <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-[18px] pb-3">
        <div class="min-w-0">
          <h2
            id="hub-servers-title"
            class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}
          >
            {gettext("Servers behind the hub")}
          </h2>
          <p class="m-0 text-xs font-medium text-[#6f6d68]">
            {gettext(
              "The CMS itself and every extension with tools. Each tool runs as the person who calls it, on this site. Press a name to open its page."
            )}
          </p>
        </div>
        <div class="flex min-w-0 max-w-full flex-wrap items-center gap-3">
          <.link
            :if={@tools}
            navigate={Routes.library_path()}
            class="whitespace-nowrap text-xs font-extrabold text-[#4f4bcc] no-underline"
            data-testid="hub-servers-all-tools"
          >
            {gettext(
              ".input {$count :number}\n.match $count\none {{The 1 tool}}\n* {{All {$count} tools}}",
              count: @tools
            )}
          </.link>
          <Components.segmented
            options={@options}
            value={@view}
            event="hub_servers_view"
            param="view"
            label={gettext("Which servers")}
            testid="hub-servers-view"
          />
        </div>
      </div>
      <Components.list_state
        :if={!@read? and @record.loading}
        status={:loading}
        rows={3}
        testid="hub-servers-skeleton"
      />
      <ServerCells.head :if={@read? and (@rows != [] or @view != "in")} />
      <ServerCells.row
        :for={server <- @rows}
        testid="hub-server-row"
        server={server.name}
        navigate={Routes.hub_site_server_path(server.key)}
        see_tools={Routes.library_path(source: server.name)}
        name={server.name}
        address={to_string(server.app)}
        kind={gettext("Inside")}
        auth={gettext("As the person")}
        tools={server.tools}
        held_back={server.off}
        off_tools={server.off_tools}
        persons={server.person}
        dropped={server.dropped}
        elsewhere={server.elsewhere}
        numbers={server.numbers}
        health={server.health}
        health_text={ServerCells.inside_health_text(server)}
        health_title={ServerCells.inside_health_title(server)}
      />
      <div :if={@read? and @view != "in"} data-testid="hub-servers-outside">
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id="hub-servers-table"
          resource={@resource}
          current_user={@context.actor}
        />
      </div>
      <div class="px-5 py-[11px] text-[11.5px] font-medium text-[#6f6d68]">
        {gettext(
          "A tool of an extension turned off on a site is not offered there. Each call still passes the site's choices, its checks and the action's own permissions. A server that stops answering is marked slow, then taken off by itself, and its tools come back when it answers again."
        )}
      </div>
    </section>
    """
  end

  ## What an agent may do

  @first_rows 6
  @more_rows 30
  @first_sources 4

  @doc "How many rows a list of the card \"What an agent may do\" shows before Show more."
  @spec first_rows() :: pos_integer()
  def first_rows, do: @first_rows

  @doc "How many more rows each Show more of that card adds."
  @spec more_rows() :: pos_integer()
  def more_rows, do: @more_rows

  @doc """
  What an agent may do on the site (#193): every tool of the hub by the verdict the door holds
  (`MishkaAutomation.Hub.Page.Agent`), See, Change and run (a tool that asks first carries a
  pill) and Only a person; how many tools are Never; and the rules kept for the site (`rules/1`).

  The sources (each extension by its short name, `MishkaAutomation.Hub.Page.Agent.label/1`, and
  each outside server) pick which tools the two lists hold (the page's `hub_agent_source`, read
  from memory). The first #{@first_sources} show; "+N" shows the rest and "Show less" hides them
  again, in the browser (`Phoenix.LiveView.JS`). Each list shows #{@first_rows} rows, then Show
  more adds #{@more_rows} at a time and Show less goes back (the page's `hub_agent_more` and
  `hub_agent_less`): no list scrolls inside the card, and a long name wraps. `context.agent`
  holds what is picked: `%{source:, shown: %{"see" => n, "change" => n, "person" => n}}`.

  ## Test ids

  `hub-workflows`, `hub-agent-sources`, each `hub-agent-source` (`data-source`, `aria-pressed`),
  `hub-agent-sources-more` (the "+N" chip), `hub-agent-sources-less`, `hub-workflows-see`,
  `hub-workflows-change`, `hub-workflows-person`, each `hub-workflow-tool` and
  `hub-only-person-line`, `hub-agent-shown` (`data-shown`, `data-total`), `hub-agent-more`,
  `hub-agent-less`, `hub-agent-never`, `hub-workflows-coding`.
  """
  def workflows(assigns) do
    facts = (assigns.record.ok? && assigns.record.result) || %{}

    agent =
      Map.get(facts, :agent) ||
        %{see: [], change: [], person: [], never: 0, sources: [], rules: []}

    view = assigns.context[:agent] || %{}
    source = view[:source] || "all"
    shown = Map.get(view, :shown, %{})
    {first, rest} = Enum.split(agent.sources, @first_sources)

    assigns =
      assigns
      |> assign(:agent, agent)
      |> assign(:source, source)
      |> assign(:first_sources, first)
      |> assign(:more_sources, rest)
      |> assign(:boxes, [
        {"see", picked(agent.see, source)},
        {"change", picked(agent.change, source)}
      ])
      |> assign(:shown, shown)

    ~H"""
    <section
      class={[card(), "min-w-0 p-5"]}
      aria-labelledby="hub-workflows-title"
      data-testid="hub-workflows"
    >
      <div class="flex min-w-0 flex-col gap-3">
        <div class="min-w-0">
          <div class="flex flex-wrap items-center justify-between gap-x-3 gap-y-1">
            <h2
              id="hub-workflows-title"
              class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}
            >
              {gettext("What an agent may do")}
            </h2>
            <button
              type="button"
              phx-click="hub_coding"
              class="inline-flex cursor-pointer items-center border-0 bg-transparent p-0 text-xs font-extrabold text-[#4f4bcc] max-[640px]:min-h-11"
              data-testid="hub-workflows-coding"
            >
              {gettext("Use your agent inside a workflow")}
            </button>
          </div>
          <p class="m-0 mt-[3px] max-w-[760px] text-xs font-medium text-[#6f6d68]">
            {gettext(
              "Every tool of the hub by what an agent may do with it here: the Library's choice, then the rules of the plugins, the rules that hold for every site, and the rules of this site, of an MCP and of a key. Press a tool to open its Library page."
            )}
          </p>
        </div>
        <div
          :if={@agent.sources != []}
          class="flex min-w-0 flex-wrap items-center gap-1.5"
          role="group"
          aria-label={gettext("Source")}
          data-testid="hub-agent-sources"
        >
          <.source_chip key="all" label={gettext("All sources")} on?={@source == "all"} />
          <.source_chip
            :for={source <- @first_sources}
            key={source.key}
            label={Gettext.dgettext(MishkaCmsCore.Gettext, "default", source.label)}
            count={source.count}
            on?={@source == source.key}
          />
          <span
            :if={@more_sources != []}
            id="hub-agent-sources-rest"
            class={[
              "contents",
              !Enum.any?(@more_sources, &(&1.key == @source)) && "hidden"
            ]}
          >
            <.source_chip
              :for={source <- @more_sources}
              key={source.key}
              label={Gettext.dgettext(MishkaCmsCore.Gettext, "default", source.label)}
              count={source.count}
              on?={@source == source.key}
            />
            <button
              type="button"
              class="mk-b2 cursor-pointer rounded-lg border-0 bg-transparent px-2 py-1 text-[11.5px] font-bold text-[#4f4bcc] max-[640px]:min-h-11"
              phx-click={sources_less()}
              data-testid="hub-agent-sources-less"
            >
              {gettext("Show less")}
            </button>
          </span>
          <button
            :if={@more_sources != []}
            id="hub-agent-sources-plus"
            type="button"
            class={[
              "mk-b2 inline-flex cursor-pointer items-center rounded-lg border border-dashed border-[#d9d7f3] bg-[#f7f6fd] px-2.5 py-1 text-[11.5px] font-bold text-[#4f4bcc] max-[640px]:min-h-11"
            ]}
            style={Enum.any?(@more_sources, &(&1.key == @source)) && "display: none"}
            aria-controls="hub-agent-sources-rest"
            aria-label={
              gettext(
                ".input {$count :number}\n.match $count\none {{Show 1 more source}}\n* {{Show {$count} more sources}}",
                count: length(@more_sources)
              )
            }
            phx-click={sources_more()}
            data-testid="hub-agent-sources-more"
          >
            +{Localized.number(length(@more_sources))}
          </button>
        </div>
      </div>
      <div class="mt-3.5 grid grid-cols-[repeat(2,minmax(0,1fr))_minmax(0,1.1fr)] items-start gap-3 max-[980px]:grid-cols-1">
        <div
          :for={_ <- ((!@record.ok? and @record.loading) && [1, 2]) || []}
          class="mk-skel mk-late min-h-[120px] rounded-xl"
          aria-busy="true"
          data-testid="hub-workflows-skeleton"
        >
        </div>
        <div
          :for={{key, tools} <- (@record.ok? && @boxes) || []}
          class="min-w-0 rounded-xl border border-[#ecebe6] bg-[#faf9f6] p-3"
          data-testid={"hub-workflows-" <> key}
        >
          <div class="flex items-center gap-2">
            <span class={[
              "flex h-7 w-7 flex-none items-center justify-center rounded-lg",
              (key == "see" && "bg-[#e9f6ef] text-[#177a53]") || "bg-[#eef1fb] text-[#3d55b8]"
            ]}>
              <Components.glyph name={(key == "see" && "eye") || "edit"} size={14} />
            </span>
            <span class="text-[12.5px] font-bold text-[#17161a]">
              {(key == "see" && gettext("See")) || gettext("Change and run")}
            </span>
            <span class="text-[11px] font-bold text-[#8a877f]">{Localized.number(length(tools))}</span>
          </div>
          <div class="mt-2 flex flex-col gap-0.5">
            <.link
              :for={tool <- Enum.take(tools, shown_rows(@shown, key))}
              navigate={Routes.tool_path(tool.name)}
              class="mk-row flex min-w-0 items-start gap-2 rounded-lg px-1.5 py-[5px] no-underline"
              data-testid="hub-workflow-tool"
              data-source={tool.source}
            >
              <span class="min-w-0 flex-auto">
                <MishkaAutomationWeb.Hub.Cells.tool_name name={tool.name} class="text-[#4f4bcc]" />
                <MishkaAutomationWeb.Hub.Cells.wire_name name={tool.name} />
                <span
                  :if={tool.summary}
                  class="block text-[11.5px] font-medium leading-[1.45] text-[#6f6d68]"
                >
                  {tool.summary}
                </span>
                <span
                  :if={tool.asks_when}
                  class="block text-[11.5px] font-semibold leading-[1.45] text-[#8a5a00]"
                  data-testid="hub-workflow-asks-when"
                >
                  {tool.asks_when}
                </span>
              </span>
              <span
                :if={tool.asks?}
                class="mt-px flex-none whitespace-nowrap rounded-full bg-[#fdf3dc] px-2 py-0.5 text-[10.5px] font-bold text-[#8a5a00]"
                data-testid="hub-workflow-asks"
              >
                {gettext("Asks first")}
              </span>
            </.link>
            <span :if={tools == []} class="px-1.5 py-1 text-[11.5px] font-medium text-[#8a877f]">
              {gettext("None here")}
            </span>
          </div>
          <.more_rows box={key} total={length(tools)} shown={shown_rows(@shown, key)} />
        </div>
        <div
          :if={@record.ok?}
          class="min-w-0 rounded-xl border border-[#f0d5dc] bg-[#fdf8f8] p-3"
          data-testid="hub-workflows-person"
        >
          <div class="flex items-center gap-2">
            <span class="flex h-7 w-7 flex-none items-center justify-center rounded-lg bg-[#fbeef1] text-[#a23a52]">
              <Components.glyph name="user" size={14} />
            </span>
            <span class="text-[12.5px] font-bold text-[#17161a]">{gettext("Only a person")}</span>
            <span class="text-[11px] font-bold text-[#8a877f]">
              {Localized.number(length(@agent.person))}
            </span>
          </div>
          <div class="mt-2.5 flex flex-col gap-[7px] text-xs font-semibold text-[#3a382f]">
            <span
              :for={line <- Enum.take(@agent.person, shown_rows(@shown, "person"))}
              class="flex items-start gap-2"
              data-testid="hub-only-person-line"
            >
              <span class="min-w-0 flex-auto [overflow-wrap:anywhere]">
                {Gettext.gettext(MishkaCmsCore.Gettext, line.line)}
              </span>
              <span class="flex-none whitespace-nowrap rounded-md border border-[#ecebe6] bg-white px-1.5 py-0.5 text-[10.5px] font-semibold text-[#5c5a54]">
                {Agent.source_text(line.source)}
              </span>
            </span>
            <span
              :if={@agent.person == []}
              class="text-[11.5px] font-medium text-[#8a877f]"
            >
              {gettext("None here")}
            </span>
          </div>
          <.more_rows
            box="person"
            total={length(@agent.person)}
            shown={shown_rows(@shown, "person")}
          />
          <div class="mt-2.5 text-[11.5px] font-medium text-[#6f6d68]">
            {gettext("Your agent can prepare each of these and ask you. It cannot do them.")}
          </div>
        </div>
      </div>
      <div
        :if={@record.ok?}
        class="mt-3 flex flex-wrap items-center justify-between gap-2 text-[11.5px] font-medium text-[#6f6d68]"
      >
        <.link
          navigate={Routes.library_path()}
          class="font-semibold text-[#4f4bcc]"
          data-testid="hub-agent-never"
        >
          {gettext(
            ".input {$count :number}\n.match $count\none {{1 tool is Never here}}\n* {{{$count} tools are Never here}}",
            count: @agent.never
          )}
        </.link>
        <span>
          {gettext(
            "The strictest rule wins. A rule only takes away; none gives an agent more than its person may do."
          )}
        </span>
      </div>
      <.rules :if={@record.ok?} agent={@agent} context={@context} shown={@shown} />
    </section>
    """
  end

  defp picked(tools, "all"), do: tools
  defp picked(tools, source), do: Enum.filter(tools, &(&1.source == source))

  defp shown_rows(shown, box), do: Map.get(shown, box, @first_rows)

  # The +N chip and Show less are one mirrored pair. The rest is `display: contents`, which has
  # no box, so `JS.hide` takes it for hidden already and does nothing: it takes and gives back
  # the `hidden` class instead. The +N chip has a box, and its own `inline-flex` would beat a
  # `hidden` class, so it is hidden and shown. What `JS` sets survives a patch.
  @doc false
  def sources_more,
    do:
      "hidden"
      |> JS.remove_class(to: "#hub-agent-sources-rest")
      |> JS.hide(to: "#hub-agent-sources-plus")

  @doc false
  def sources_less,
    do:
      "hidden"
      |> JS.add_class(to: "#hub-agent-sources-rest")
      |> JS.show(to: "#hub-agent-sources-plus", display: "inline-flex")

  attr(:key, :string, required: true)
  attr(:label, :string, required: true)
  attr(:count, :integer, default: nil)
  attr(:on?, :boolean, default: false)

  defp source_chip(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="hub_agent_source"
      phx-value-source={@key}
      aria-pressed={to_string(@on?)}
      class={[
        "mk-b2 inline-flex cursor-pointer items-center gap-1.5 whitespace-nowrap rounded-lg border px-2.5 py-1 text-[11.5px] font-semibold max-[640px]:min-h-11",
        (@on? && "border-[#c9c6f2] bg-[#f2f1fc] text-[#4f4bcc]") ||
          "border-[#ecebe6] bg-white text-[#3a382f]"
      ]}
      data-testid="hub-agent-source"
      data-source={@key}
    >
      {@label}
      <span :if={@count} class={(@on? && "text-[#6d69e6]") || "text-[#8a877f]"}>
        {Localized.number(@count)}
      </span>
    </button>
    """
  end

  attr(:box, :string, required: true)
  attr(:total, :integer, required: true)
  attr(:shown, :integer, required: true)

  defp more_rows(assigns) do
    ~H"""
    <div
      :if={@total > first_rows()}
      class="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1 border-t border-[#ecebe6] px-1.5 pt-2"
      data-testid="hub-agent-shown"
      data-box={@box}
      data-shown={min(@shown, @total)}
      data-total={@total}
    >
      <span class="text-[11px] font-semibold text-[#8a877f]">
        {gettext("{$shown} of {$total}", shown: min(@shown, @total), total: @total)}
      </span>
      <button
        :if={@shown < @total}
        type="button"
        phx-click="hub_agent_more"
        phx-value-box={@box}
        class="cursor-pointer border-0 bg-transparent p-0 text-[11.5px] font-bold text-[#4f4bcc] max-[640px]:min-h-11"
        data-testid="hub-agent-more"
      >
        {gettext("Show more")}
      </button>
      <button
        :if={@shown > first_rows()}
        type="button"
        phx-click="hub_agent_less"
        phx-value-box={@box}
        class="cursor-pointer border-0 bg-transparent p-0 text-[11.5px] font-bold text-[#5c5a54] max-[640px]:min-h-11"
        data-testid="hub-agent-less"
      >
        {gettext("Show less")}
      </button>
    </div>
    """
  end

  ## The rules kept here

  attr(:agent, :map, required: true)
  attr(:context, :map, required: true)
  attr(:shown, :map, default: %{})

  @doc false
  def rules(assigns) do
    assigns =
      assigns
      |> assign(:site_id, assigns.context[:site_id])
      |> assign(:manage?, McpWindow.manage?(assigns.context[:actor]))

    ~H"""
    <div class="mt-3.5 border-t border-[#ecebe6] pt-3.5" data-testid="hub-rules">
      <div class="flex flex-wrap items-center justify-between gap-2">
        <div class="min-w-0">
          <div class="text-[13px] font-bold text-[#17161a]">
            {(@site_id && gettext("Rules of this site")) || gettext("Rules of All sites")}
          </div>
          <div class="text-[11.5px] font-medium text-[#6f6d68]">
            {(@site_id &&
                gettext(
                  "The strictest rule wins. Locked rules come from an extension or All sites; add your own for this site."
                )) ||
              gettext(
                "The strictest rule wins. A rule here holds on every site, and no site can take it away; extensions' rules are locked."
              )}
          </div>
        </div>
        <Components.action_button
          :if={@manage?}
          variant={:primary}
          icon="plus"
          phx-click="hub_rule_new"
          class="whitespace-nowrap max-[640px]:h-11"
          data-testid="hub-rule-add"
        >
          {gettext("Add a rule")}
        </Components.action_button>
      </div>
      <div class="mt-2" data-testid="hub-rules-table">
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id="hub-rules-table"
          resource={HubSiteRule}
          current_user={@context.actor}
        />
      </div>
    </div>
    """
  end

  ## Every call

  @doc """
  The dark call log: every call through the hub, newest first, as it happens. Its line under the
  title says which calls leave a row: a tool's call, a Lua script and a refused input do; the
  catalogue's reads (`find_tools`, `describe_tool`, `lua_docs`) and `decision_status` do not, and
  what an agent writes on its own waiting question (`MishkaAutomation.Hub.AskedCard`) does
  (ADR 0025, point 13).
  """
  def calls(assigns) do
    facts = (assigns.record.ok? && assigns.record.result) || nil
    held? = assigns.context[:live_held] not in [nil, :off]

    assigns =
      assigns
      |> assign(:asked, facts && is_binary(assigns.context[:site_id]) && facts.numbers.asked)
      |> assign(:held?, held?)
      |> assign(:resource, HubCall)

    ~H"""
    <Components.dark_block
      tag="section"
      class={[dark(), "min-w-0 px-5 py-[18px]"]}
      aria-labelledby="hub-calls-title"
      data-testid="hub-calls"
    >
      <div class="flex items-center gap-2 text-[13px] font-bold">
        <span class={[Components.mono_font(), "text-[#b3b0a8]"]}>&gt;_</span>
        <h2 id="hub-calls-title" class="m-0 text-[13px] font-bold text-white">
          {gettext("Every call, as it happens")}
        </h2>
        <span class="flex-auto"></span>
        <span
          class={[
            "inline-flex items-center gap-1.5 text-[11px] font-bold",
            (@held? && "text-[#f0b453]") || "text-[#4fd39f]"
          ]}
          data-testid="hub-calls-state"
        >
          <span class={[
            "h-1.5 w-1.5 rounded-full",
            (@held? && "bg-[#f0b453]") || "mk-blink bg-[#4fd39f]"
          ]}></span>
          {(@held? && gettext("paused")) || gettext("live")}
        </span>
      </div>
      <p
        class="m-0 mt-1 text-[11.5px] font-medium text-[#b3b0a8]"
        data-testid="hub-calls-help"
      >
        {gettext(
          "A tool's call, a Lua script and a refused input each leave a line. find_tools, describe_tool, lua_docs and decision_status only read, so they leave none, though each counts against the calls a minute."
        )}
      </p>
      <div class="mt-2.5">
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id="hub-calls"
          resource={@resource}
          current_user={@context.actor}
        />
      </div>
      <.link
        :if={is_integer(@asked) and @asked > 0}
        navigate={Routes.decisions_path()}
        class="mt-3 inline-block text-[11.5px] font-bold text-[#f0b453] no-underline"
        data-testid="hub-calls-asked"
      >
        {gettext(
          ".input {$count :number}\n.match $count\none {{1 call asked a person today}}\n* {{{$count} calls asked a person today}}",
          count: @asked
        )}
      </.link>
    </Components.dark_block>
    """
  end

  defp card, do: @card
  defp dark, do: @dark
end
