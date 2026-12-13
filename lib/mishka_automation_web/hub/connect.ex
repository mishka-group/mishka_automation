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
    * `ways`: the ways in it offers, `[:browser, :key]` unless told; one way shows no picker;
    * `token`: the real key, only in the drawer that shows a new key once; the lines write it in
      place of the environment variable;
    * `registration?`: whether the site lets agents register themselves, which Cursor's browser
      sign-in needs.

  Picking an agent or a way is the component's own state: nothing is read, nothing is sent.

  ## Test ids

  `hub-connect` (with `data-agent` and `data-way`), each `hub-connect-agent-<key>` (with
  `aria-checked`), each `hub-connect-way-<browser|key>`, and each block `hub-connect-block` (with
  `data-note` for a note) holding `hub-connect-text` and `hub-connect-copy`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Connect
  alias MishkaAutomationWeb.Components
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @impl true
  def mount(socket) do
    new_socket = assign(socket, agents: Connect.agents(), agent: nil, way: nil)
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
        true -> assign(socket, :agent, key)
        false -> socket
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
          <button
            :if={!block[:note]}
            type="button"
            phx-click={LivePage.copy(block.text)}
            class={copy_class(@look)}
            data-testid="hub-connect-copy"
          >
            <Components.glyph name="copy" size={12} />
            {gettext("Copy")}
          </button>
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
    """
  end

  defp pickers(%{look: :dark} = assigns) do
    ~H"""
    <div
      class="flex flex-wrap items-center gap-1.5"
      role="radiogroup"
      aria-label={gettext("Works with")}
    >
      <span class="mr-0.5 text-[11px] font-semibold text-[#a8a5a0]">{gettext("Works with")}</span>
      <button
        :for={agent <- @agents}
        type="button"
        role="radio"
        aria-checked={to_string(agent.key == @agent)}
        phx-click="connect_agent"
        phx-value-agent={agent.key}
        phx-target={@myself}
        class={[
          "cursor-pointer rounded-[7px] border px-[9px] py-[3px] text-[11px] font-semibold",
          (agent.key == @agent && "border-[#8b87ff] bg-[#3b3973] text-white") ||
            "border-[#3a3842] bg-[#26252c] text-[#e8e6ef]"
        ]}
        data-testid={"hub-connect-agent-" <> agent.key}
      >
        {words(agent.label)}
      </button>
    </div>
    <div
      :if={length(@ways) > 1}
      class="flex flex-wrap items-center gap-1.5"
      role="radiogroup"
      aria-label={gettext("How it signs in")}
    >
      <button
        :for={way <- @ways}
        type="button"
        role="radio"
        aria-checked={to_string(way == @way)}
        phx-click="connect_way"
        phx-value-way={way}
        phx-target={@myself}
        class={[
          "cursor-pointer rounded-[7px] border px-[9px] py-[3px] text-[11px] font-semibold",
          (way == @way && "border-[#8b87ff] bg-[#3b3973] text-white") ||
            "border-[#3a3842] bg-[#26252c] text-[#e8e6ef]"
        ]}
        data-testid={"hub-connect-way-#{way}"}
      >
        {way_label(way)}
      </button>
    </div>
    """
  end

  defp pickers(assigns) do
    ~H"""
    <div class="rounded-2xl border border-[#ecebe6] bg-white p-[18px]">
      <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
        {gettext("Your agent")}
      </div>
      <div class="mt-0.5 text-xs font-medium text-[#6f6d68]">
        {gettext("Pick the agent to see its own setup.")}
      </div>
      <div
        class="mt-3 grid grid-cols-5 gap-2.5 max-[980px]:grid-cols-2 max-[640px]:grid-cols-1"
        role="radiogroup"
        aria-label={gettext("Your agent")}
      >
        <button
          :for={agent <- @agents}
          type="button"
          role="radio"
          aria-checked={to_string(agent.key == @agent)}
          phx-click="connect_agent"
          phx-value-agent={agent.key}
          phx-target={@myself}
          class={card_class(agent.key == @agent)}
          data-testid={"hub-connect-agent-" <> agent.key}
        >
          <.dot on={agent.key == @agent} />
          <span class="text-[13px] font-bold">{words(agent.label)}</span>
        </button>
      </div>
    </div>
    <div :if={length(@ways) > 1} class="rounded-2xl border border-[#ecebe6] bg-white p-[18px]">
      <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
        {gettext("How it signs in")}
      </div>
      <div class="mt-0.5 text-xs font-medium text-[#6f6d68]">
        {gettext("Pick how the agent proves who it is.")}
      </div>
      <div
        class="mt-3 grid grid-cols-2 gap-2.5 max-[640px]:grid-cols-1"
        role="radiogroup"
        aria-label={gettext("How it signs in")}
      >
        <button
          :for={way <- @ways}
          type="button"
          role="radio"
          aria-checked={to_string(way == @way)}
          phx-click="connect_way"
          phx-value-way={way}
          phx-target={@myself}
          class={card_class(way == @way)}
          data-testid={"hub-connect-way-#{way}"}
        >
          <.dot on={way == @way} />
          <span class="min-w-0 text-left">
            <span class="block text-[13px] font-bold">{way_label(way)}</span>
            <span class="block text-[11.5px] font-medium text-[#6f6d68]">{way_text(way)}</span>
          </span>
        </button>
      </div>
    </div>
    """
  end

  attr(:on, :boolean, required: true)

  defp dot(assigns) do
    ~H"""
    <span class={[
      "flex size-4 flex-none items-center justify-center rounded-full border-2",
      (@on && "border-[#5b57e0]") || "border-[#cfcdc6]"
    ]}>
      <span :if={@on} class="size-2 rounded-full bg-[#5b57e0]"></span>
    </span>
    """
  end

  defp words(label), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", label)

  @doc "A way in, as its picker says it."
  @spec way_label(atom()) :: String.t()
  def way_label(:browser), do: gettext("Sign in with the browser")
  def way_label(:key), do: gettext("With a key")

  defp way_text(:browser),
    do: gettext("The person signs in to the site, and the agent acts as them.")

  defp way_text(:key),
    do:
      gettext(
        "A key made on the Keys and sign-ins tab, read from the environment variable MISHKA_MCP_KEY."
      )

  defp card_class(true),
    do:
      "flex cursor-pointer items-center gap-2.5 rounded-xl border border-[#5b57e0] bg-[#f6f5ff] px-3.5 py-3 text-[#17161a]"

  defp card_class(false),
    do:
      "mk-b2 flex cursor-pointer items-center gap-2.5 rounded-xl border border-[#ecebe6] bg-white px-3.5 py-3 text-[#17161a]"

  defp block_class(:dark, _note), do: "rounded-xl border border-[#2c2a31] bg-[#1f1e24] p-3"
  defp block_class(_light, _note), do: "rounded-2xl border border-[#ecebe6] bg-white p-[18px]"

  defp title_class(:dark), do: "text-[10.5px] font-bold uppercase tracking-[0.1em] text-[#a8a5a0]"

  defp title_class(_light),
    do: ["text-[15px] font-semibold text-[#17161a]", Components.space_font()]

  defp sub_class(:dark), do: "mt-0.5 text-[11px] font-medium text-[#8a877f]"
  defp sub_class(_light), do: "mt-0.5 text-xs font-medium text-[#6f6d68]"

  defp copy_class(:dark),
    do:
      "mk-btn inline-flex flex-none cursor-pointer items-center gap-1.5 rounded-lg border border-white/20 bg-transparent px-2.5 py-1 text-[11.5px] font-bold text-white"

  defp copy_class(_light),
    do:
      "mk-b2 inline-flex flex-none cursor-pointer items-center gap-1.5 rounded-[9px] border border-[#ecebe6] bg-white px-2.5 py-1 text-[11.5px] font-bold text-[#3a382f]"

  defp code_class(:dark),
    do:
      "m-0 mt-2 whitespace-pre-wrap rounded-lg bg-[#17161a] px-3 py-2.5 text-[11.5px] leading-[1.6] text-[#c9c7d1] [overflow-wrap:anywhere]"

  defp code_class(_light),
    do:
      "m-0 mt-3 whitespace-pre-wrap rounded-xl bg-[#17161a] px-3.5 py-3 text-[11.5px] leading-[1.6] text-[#e8e6f0] [overflow-wrap:anywhere]"

  defp note_class(:dark), do: "text-[#b3b0a8]"
  defp note_class(_light), do: "text-[#3a382f]"
end
