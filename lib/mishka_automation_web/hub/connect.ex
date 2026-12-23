# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.Connect do
  @moduledoc """
  How to connect an agent to one hub address (#188, design boards Hub and MCP, Connect): pick the
  agent (`MishkaAutomation.Hub.Connect.agents/0`, the plugins of `"hub:connect"`), pick how it
  signs in (through the browser, or with a key read from `MISHKA_MCP_KEY`), and read that agent's
  exact setup for this address, each block with Copy. One component for the hub's address card
  (`look: :dark`), One MCP's Connect tab and the drawer that shows a new key once (`look: :light`).

  Its attributes:

    * `address`: the full address (`https://<site>/mcp/shop`), and `path` its last part (`shop`),
      which names it in the agent (`mishka-shop`);
    * `ways`: the ways in it offers, `[:browser, :key]` unless told, `[:open]` for an MCP open
      to anyone (#188 stage 7), whose lines carry no key; one way shows no picker;
    * `token`: the real key, only in the drawer that shows a new key once; the lines write it in
      place of the environment variable;
    * `registration?`: whether the site lets agents register themselves, which Cursor's browser
      sign-in needs;
    * `more`: the page's event the dark card's "Coding agents" sends (no button without it); the
      hub page answers that they come later.

  The dark look is one compact box of a fixed height on a screen wider than a phone: the agent
  chips and the way toggle above and in it, the commands (each with its Copy) and the notes folded
  under "Good to know", so pressing an agent or a way never moves what is below the card. The
  light look's agents are chips that wrap onto another row, each its dot and name on one line and
  44 px tall, so they fit the key drawer as well as the Connect tab, at every width.

  Picking an agent or a way only changes the setup shown: nothing is read, saved or sent to the
  site, and any MCP client may connect with the address, so the picks are not access settings.
  The agents are a tab list (`role=tablist`, `MishkaAutomationWeb.Components.tabs/1`): the left
  and right arrows move the shown agent and its tab takes the focus. The ways are a switch
  labelled "Show setup for".

  ## Test ids

  `hub-connect` (with `data-agent` and `data-way`), the agents' `hub-connect-agents`, each
  `hub-connect-agent-<key>` (with `aria-selected`), each `hub-connect-way-<browser|key>` (with
  `aria-pressed`), the line saying any client may connect `hub-connect-any-client`, and each
  block `hub-connect-block` (with `data-note` for a note) holding `hub-connect-text` and
  `hub-connect-copy`, whose `hub-connect-copied` reads "Copied" for a moment after a press.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Connect
  alias MishkaAutomationWeb.Components
  alias MishkaCmsCoreWeb.Live.Admin.LivePage
  alias Phoenix.LiveView.JS

  @impl true
  def mount(socket) do
    new_socket = assign(socket, agents: Connect.agents(), agent: nil, way: nil, focus: false)
    {:ok, new_socket}
  end

  @impl true
  def update(assigns, socket) do
    ways = Map.get(assigns, :ways, [:browser, :key])

    new_socket =
      socket
      |> assign(assigns)
      |> assign(:ways, ways)
      |> assign_new(:look, fn -> :light end)
      |> assign_new(:token, fn -> nil end)
      |> assign_new(:registration?, fn -> true end)
      |> assign_new(:more, fn -> nil end)
      |> assign(:way, picked_way(socket.assigns.way, ways))
      |> assign(:agent, socket.assigns.agent || first_key(socket.assigns.agents))

    {:ok, new_socket}
  end

  defp picked_way(way, ways), do: (way in ways && way) || List.first(ways)

  defp first_key([%{key: key} | _rest]), do: key
  defp first_key([]), do: nil

  @impl true
  def handle_event("connect_agent", %{"agent" => key}, socket) do
    new_socket =
      case Enum.any?(socket.assigns.agents, &(&1.key == key)) do
        true -> assign(socket, agent: key, focus: false)
        false -> socket
      end

    {:noreply, new_socket}
  end

  def handle_event("connect_key", %{"key" => key}, socket) do
    keys = Enum.map(socket.assigns.agents, & &1.key)

    new_socket =
      case Components.arrow_target(key, keys, socket.assigns.agent) do
        nil -> socket
        target -> assign(socket, agent: target, focus: true)
      end

    {:noreply, new_socket}
  end

  def handle_event("connect_way", %{"way" => way}, socket) do
    new_socket =
      case Enum.find(socket.assigns.ways, &(Atom.to_string(&1) == way)) do
        nil -> socket
        found -> assign(socket, :way, found)
      end

    {:noreply, new_socket}
  end

  @impl true
  def render(assigns) do
    agent = Connect.agent(assigns.agents, assigns.agent)

    blocks =
      case agent do
        nil ->
          []

        agent ->
          Connect.lines(agent, %{
            address: assigns.address,
            name: Connect.client_name(assigns.path),
            way: assigns.way,
            token: assigns.token,
            registration?: assigns.registration?
          })
      end

    assigns =
      assigns
      |> assign(:shown, agent)
      |> assign(:blocks, blocks)

    draw(assigns)
  end

  # The hub's address card: one compact box, the same size for every agent and way, with the
  # commands in it and the notes folded under "Good to know".
  defp draw(%{look: :dark} = assigns) do
    {notes, commands} = Enum.split_with(assigns.blocks, & &1[:note])

    assigns =
      assigns
      |> assign(:notes, notes)
      |> assign(:commands, commands)

    ~H"""
    <div
      id={@id}
      class="flex flex-col gap-2.5"
      data-testid="hub-connect"
      data-agent={@shown && @shown.key}
      data-way={@way}
    >
      <div class="flex flex-wrap items-center justify-between gap-x-3 gap-y-2">
        <div class="flex min-w-0 flex-wrap items-center gap-1.5">
          <span class="mr-0.5 text-[11px] font-semibold text-[#a8a5a0]">
            {gettext("Works with")}
          </span>
          <Components.tabs
            id={@id <> "-agents"}
            label={gettext("Works with")}
            options={agent_options(@agents)}
            value={@agent}
            event="connect_agent"
            param="agent"
            target={@myself}
            keys="connect_key"
            focus={@focus}
            panel={@id <> "-panel"}
            testid="hub-connect-agent"
            list_class="flex min-w-0 flex-wrap items-center gap-1.5"
            tab_class={chip_class()}
          />
        </div>
        <button
          :if={@more}
          type="button"
          phx-click={@more}
          class="inline-flex cursor-pointer items-center border-0 bg-transparent p-0 text-[12px] font-bold text-[#a5a1ff] max-[640px]:min-h-11"
          data-testid="hub-connect-more"
        >
          {gettext("Coding agents")}
        </button>
      </div>
      <div
        id={@id <> "-panel"}
        role="tabpanel"
        aria-label={@shown && words(@shown.label)}
        class={[
          "flex flex-col gap-2.5 rounded-xl border border-[#2c2a31] bg-[#1f1e24] p-3 sm:h-[17rem] sm:overflow-y-auto",
          Components.thin_scroll(:dark)
        ]}
        data-testid="hub-connect-box"
      >
        <div class="flex flex-wrap items-center justify-between gap-2">
          <span class="text-[13px] font-bold text-white">{@shown && words(@shown.label)}</span>
          <div
            :if={length(@ways) > 1}
            class="flex flex-wrap items-center gap-1.5"
            role="group"
            aria-label={gettext("Show setup for")}
          >
            <span class="text-[11px] font-semibold text-[#a8a5a0]">
              {gettext("Show setup for")}
            </span>
            <button
              :for={way <- @ways}
              type="button"
              aria-pressed={to_string(way == @way)}
              phx-click="connect_way"
              phx-value-way={way}
              phx-target={@myself}
              class={chip_class(way == @way)}
              data-testid={"hub-connect-way-#{way}"}
            >
              {way_label(way)}
            </button>
          </div>
        </div>
        <p
          class="m-0 text-[11.5px] font-medium leading-[1.5] text-[#b3b0a8]"
          data-testid="hub-connect-any-client"
        >
          {any_client()}
        </p>
        <div :for={block <- @commands} data-testid="hub-connect-block">
          <div class="text-[10.5px] font-bold uppercase tracking-[0.1em] text-[#a8a5a0]">
            {block[:title]}
            <span
              :if={block[:sub]}
              class="font-medium normal-case tracking-normal text-[#8a877f]"
            >
              {block[:sub]}
            </span>
          </div>
          <div class="mt-1 flex items-start gap-2 rounded-lg bg-[#17161a] py-2 pr-2 pl-3">
            <pre
              class={[
                Components.mono_font(),
                "m-0 min-w-0 flex-auto whitespace-pre-wrap text-[11.5px] leading-[1.6] text-[#c9c7d1] [overflow-wrap:anywhere]"
              ]}
              data-testid="hub-connect-text"
            >{block.text}</pre>
            <.copy_button text={block.text} look={:dark} />
          </div>
        </div>
        <details :if={@notes != []} class="group mt-auto" data-testid="hub-connect-notes">
          <summary class="inline-flex cursor-pointer list-none items-center gap-1 text-[11.5px] font-bold text-[#b3b0a8] max-[640px]:min-h-11 [&::-webkit-details-marker]:hidden">
            {gettext("Good to know")}
          </summary>
          <p
            :for={note <- @notes}
            class="m-0 mt-1 text-[11.5px] font-medium leading-[1.55] text-[#b3b0a8]"
            data-testid="hub-connect-block"
            data-note="true"
          >
            <span data-testid="hub-connect-text">{note.text}</span>
          </p>
        </details>
      </div>
    </div>
    """
  end

  defp draw(assigns) do
    ~H"""
    <div
      id={@id}
      class="flex flex-col gap-3"
      data-testid="hub-connect"
      data-agent={@shown && @shown.key}
      data-way={@way}
    >
      {pickers(assigns)}
      <div
        id={@id <> "-panel"}
        role="tabpanel"
        aria-label={@shown && words(@shown.label)}
        class="flex flex-col gap-3"
      >
        <div
          :for={block <- @blocks}
          class={block_class(@look, block[:note])}
          data-testid="hub-connect-block"
          data-note={block[:note] && "true"}
        >
          <div class="flex items-start justify-between gap-3">
            <div class="min-w-0">
              <div class={title_class(@look)}>{block[:title]}</div>
              <div :if={block[:sub]} class={sub_class(@look)}>{block[:sub]}</div>
            </div>
            <.copy_button :if={!block[:note]} text={block.text} look={@look} />
          </div>
          <p
            :if={block[:note]}
            class={["m-0 mt-1.5 text-[12px] font-medium leading-[1.55]", note_class(@look)]}
            data-testid="hub-connect-text"
          >
            {block.text}
          </p>
          <pre
            :if={!block[:note]}
            class={[Components.mono_font(), code_class(@look)]}
            data-testid="hub-connect-text"
          >{block.text}</pre>
        </div>
      </div>
    </div>
    """
  end

  defp chip_class(on?) do
    [
      "cursor-pointer rounded-[7px] border px-[9px] py-[3px] text-[11px] font-semibold max-[640px]:min-h-11 max-[640px]:px-3",
      (on? && "border-[#8b87ff] bg-[#3b3973] text-white") ||
        "border-[#3a3842] bg-[#26252c] text-[#e8e6ef]"
    ]
  end

  defp chip_class do
    "cursor-pointer rounded-[7px] border border-[#3a3842] bg-[#26252c] px-[9px] py-[3px] text-[11px] font-semibold text-[#e8e6ef] aria-selected:border-[#8b87ff] aria-selected:bg-[#3b3973] aria-selected:text-white max-[640px]:min-h-11 max-[640px]:px-3"
  end

  defp agent_options(agents),
    do: Enum.map(agents, &%{value: &1.key, label: words(&1.label)})

  defp way_options(ways),
    do: Enum.map(ways, &%{value: Atom.to_string(&1), label: way_label(&1)})

  defp any_client,
    do: gettext("Any MCP client may connect. This only changes the instructions shown.")

  defp pickers(assigns) do
    ~H"""
    <div class="rounded-2xl border border-[#ecebe6] bg-white p-[18px]">
      <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
        {gettext("Your agent")}
      </div>
      <div class="mt-0.5 text-xs font-medium text-[#6f6d68]" data-testid="hub-connect-any-client">
        {any_client()}
      </div>
      <div class="mt-3">
        <Components.tabs
          id={@id <> "-agents"}
          label={gettext("Your agent")}
          options={agent_options(@agents)}
          value={@agent}
          event="connect_agent"
          param="agent"
          target={@myself}
          keys="connect_key"
          focus={@focus}
          panel={@id <> "-panel"}
          testid="hub-connect-agent"
        />
      </div>
    </div>
    <div :if={length(@ways) > 1} class="rounded-2xl border border-[#ecebe6] bg-white p-[18px]">
      <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
        {gettext("Show setup for")}
      </div>
      <div class="mt-0.5 text-xs font-medium text-[#6f6d68]">{way_text(@way)}</div>
      <div class="mt-3">
        <Components.segmented
          options={way_options(@ways)}
          value={@way}
          event="connect_way"
          param="way"
          target={@myself}
          label={gettext("Show setup for")}
          testid="hub-connect-way"
        />
      </div>
    </div>
    """
  end

  defp words(label), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", label)

  @doc "A way in, as its picker says it."
  @spec way_label(atom()) :: String.t()
  def way_label(:browser), do: gettext("Sign in with the browser")
  def way_label(:key), do: gettext("With a key")
  def way_label(:open), do: gettext("With no key")

  defp way_text(:browser),
    do: gettext("The person signs in to the site, and the agent acts as them.")

  defp way_text(:open),
    do: gettext("Anyone may call it with no key and no sign-in, so the lines carry none.")

  defp way_text(:key),
    do:
      gettext(
        "A key made on the Keys and sign-ins tab, read from the environment variable MISHKA_MCP_KEY."
      )

  defp block_class(_light, _note), do: "rounded-2xl border border-[#ecebe6] bg-white p-[18px]"

  defp title_class(_light),
    do: ["text-[15px] font-semibold text-[#17161a]", Components.space_font()]

  defp sub_class(_light), do: "mt-0.5 text-xs font-medium text-[#6f6d68]"

  # A Copy button: the browser copies `text`, the page says "Copied." in a toast, and the button
  # itself reads "Copied" for a moment and a half (`JS.transition/2` holds `mk-copied` on it).
  attr(:text, :string, required: true)
  attr(:look, :atom, required: true)

  defp copy_button(assigns) do
    ~H"""
    <button
      type="button"
      phx-click={@text |> LivePage.copy() |> JS.transition("mk-copied", time: 1500)}
      class={["group", copy_class(@look)]}
      data-testid="hub-connect-copy"
    >
      <Components.glyph name="copy" size={12} class="group-[.mk-copied]:hidden" />
      <Components.glyph name="check" size={12} class="hidden group-[.mk-copied]:inline" />
      <span class="group-[.mk-copied]:hidden">{gettext("Copy")}</span>
      <span
        class="hidden group-[.mk-copied]:inline"
        aria-live="polite"
        data-testid="hub-connect-copied"
      >
        {gettext("Copied")}
      </span>
    </button>
    """
  end

  defp copy_class(:dark),
    do:
      "mk-btn inline-flex flex-none cursor-pointer items-center gap-1.5 rounded-lg border border-white/20 bg-transparent px-2.5 py-1 text-[11.5px] font-bold text-white max-[640px]:min-h-11"

  defp copy_class(_light),
    do:
      "mk-b2 inline-flex flex-none cursor-pointer items-center gap-1.5 rounded-[9px] border border-[#ecebe6] bg-white px-2.5 py-1 text-[11.5px] font-bold text-[#3a382f]"

  defp code_class(_light),
    do: [
      "m-0 mt-3 whitespace-pre-wrap rounded-xl px-3.5 py-3 text-[11.5px] leading-[1.6] text-[#e8e6f0] [overflow-wrap:anywhere]",
      Components.dark_block_class()
    ]

  defp note_class(_light), do: "text-[#3a382f]"
end
