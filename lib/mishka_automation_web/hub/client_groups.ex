# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ClientGroups do
  @moduledoc """
  "Groups of the hub" on one client's "What it may call" tab (#67, design board Client): every tool
  group of its site, its address, how many tools it has and what it is for, with "Connected" on the
  one the client gets and "Not allowed" on the others. Its own group is first; the rest are ten to
  a page, and searchable once there is more than one page.

      <.live_component
        module={MishkaAutomationWeb.Hub.ClientGroups}
        id="hub-client-groups"
        actor={@context.actor}
        client={@record}
        change?={"change_scope" in @context.heads}
      />

  `change?` draws Change, which presses the page's own "Change what it may call" (`head_change_scope`),
  for who may. The groups are read once (`MishkaAutomation.Hub.Page.Facts.group_rows/2`), and again
  when the page sends `reread: true`.

  ## Test ids

  `hub-client-groups`, `hub-client-group-row` (with `data-group`, `data-on`),
  `hub-client-groups-change`, `hub-client-groups-find`, `hub-client-groups-pages`,
  `hub-client-groups-limit`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomationWeb.Components
  alias MishkaCmsCore.Localized
  alias Phoenix.LiveView.JS

  @per 10
  @cols "grid-cols-[minmax(0,1.1fr)_minmax(0,150px)_70px_minmax(0,1.4fr)_120px]"

  @impl true
  def mount(socket), do: {:ok, assign(socket, q: "", page: 1)}

  @impl true
  def update(%{reread: true}, socket), do: {:ok, read(socket)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :actor, :client, :change?]))
      |> read_once()

    {:ok, new_socket}
  end

  defp read_once(%{assigns: %{groups: _read}} = socket), do: socket
  defp read_once(socket), do: read(socket)

  defp read(%{assigns: %{client: %{site_id: site_id}, actor: actor}} = socket) do
    MishkaGervaz.Messages.assign_async(socket, :groups, fn ->
      {:ok, %{groups: Facts.group_rows(site_id, actor)}}
    end)
  end

  @impl true
  def handle_event("find", %{"q" => q}, socket) when is_binary(q),
    do: {:noreply, assign(socket, q: q |> String.trim() |> String.slice(0, 120), page: 1)}

  def handle_event("page", %{"page" => page}, socket) do
    case Integer.parse(to_string(page)) do
      {number, ""} -> {:noreply, assign(socket, :page, number)}
      _bad -> {:noreply, socket}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    all = (assigns.groups.ok? && assigns.groups.result) || []
    kept = all |> Enum.filter(&hit?(&1, assigns.q)) |> own_first(assigns.client.group)
    pages = max(1, ceil(length(kept) / @per))
    at = assigns.page |> max(1) |> min(pages)

    assigns =
      assign(assigns,
        shown: Enum.slice(kept, (at - 1) * @per, @per),
        at: at,
        pages: pages,
        find?: length(all) > @per,
        cols: @cols
      )

    ~H"""
    <div id={@id} class="min-w-0">
      <Components.block
        title={gettext("Groups of the hub")}
        sub={gettext("It is connected to one and gets only its tools.")}
        testid="hub-client-groups"
      >
        <:actions>
          <form
            :if={@find?}
            id={@id <> "-find"}
            phx-change="find"
            phx-submit="find"
            phx-target={@myself}
            class="w-[220px] max-[640px]:w-full"
          >
            <input
              type="search"
              name="q"
              value={@q}
              aria-label={gettext("Find a group")}
              placeholder={gettext("Find a group")}
              phx-debounce="250"
              autocomplete="off"
              class="h-9 w-full rounded-lg border border-[#e4e2dc] bg-white px-3 text-[12.5px] font-medium text-[#17161a]"
              data-testid="hub-client-groups-find"
            />
          </form>
          <Components.action_button
            :if={@change?}
            variant={:primary}
            phx-click={JS.push("head_change_scope")}
            data-testid="hub-client-groups-change"
          >
            {gettext("Change")}
          </Components.action_button>
        </:actions>

        <Components.list_state :if={@groups.loading && !@groups.ok?} status={:loading} rows={4} />
        <Components.list_state
          :if={@groups.failed}
          status={:error}
          title={gettext("The groups could not be read")}
          text={gettext("Open the tab again in a moment.")}
        />
        <Components.list_head :if={@shown != []} cols={@cols} class={Components.card_mode(:head)}>
          <span>{gettext("Group")}</span>
          <span>{gettext("Address")}</span>
          <span class="text-right">{gettext("Tools")}</span>
          <span>{gettext("For")}</span>
          <span>{gettext("This client")}</span>
        </Components.list_head>
        <Components.list_state
          :if={@groups.ok? && @shown == []}
          status={:empty}
          title={gettext("No group fits \"{$q}\"", q: @q)}
        />
        <div class="max-[980px]:px-5 max-[980px]:pt-1">
          <div
            :for={group <- @shown}
            class={[
              "grid items-center gap-3 border-b border-[#f0efea] px-5 py-3",
              @cols,
              Components.card_mode(:row),
              "max-[980px]:bg-white"
            ]}
            data-testid="hub-client-group-row"
            data-group={group.key}
            data-on={to_string(group.key == @client.group)}
          >
            <span class={[
              "min-w-0 truncate text-[12.5px] font-bold text-[#17161a]",
              Components.card_mode(:wide)
            ]}>
              {group.label}
            </span>
            <span class={[
              Components.mono_font(),
              "min-w-0 truncate text-[11.5px] text-[#17161a]",
              Components.card_mode(:cell)
            ]}>
              <Components.card_label>{gettext("Address")}</Components.card_label>
              /mcp/{group.path}
            </span>
            <span class={[
              Components.mono_font(),
              "text-right text-xs text-[#17161a]",
              Components.card_mode(:cell)
            ]}>
              <Components.card_label>{gettext("Tools")}</Components.card_label>
              {Localized.number(group.tools)}
            </span>
            <span class={[
              "min-w-0 text-[11.5px] font-medium text-[#6f6d68]",
              Components.card_mode(:wide)
            ]}>
              {group.summary || "—"}
            </span>
            <span class={Components.card_mode(:cell)}>
              <Components.card_label>{gettext("This client")}</Components.card_label>
              <span class={[
                "inline-flex rounded-[20px] px-[9px] py-[3px] text-[10.5px] font-bold",
                look(group.key == @client.group)
              ]}>
                {(group.key == @client.group && gettext("Connected")) || gettext("Not allowed")}
              </span>
            </span>
          </div>
        </div>
        <div class="flex flex-wrap items-center justify-between gap-3 px-5 py-3">
          <p
            class="m-0 min-w-0 flex-[1_1_260px] text-[11.5px] font-medium text-[#6f6d68]"
            data-testid="hub-client-groups-limit"
          >
            {limit_text(@client)}
          </p>
          <Components.pager
            :if={@pages > 1}
            page={@at}
            pages={@pages}
            target={@myself}
            testid="hub-client-groups-pages"
          />
        </div>
      </Components.block>
    </div>
    """
  end

  defp hit?(_group, ""), do: true

  defp hit?(group, q) do
    words = String.downcase(q)

    Enum.any?(
      [group.label, group.path, group.summary],
      &(is_binary(&1) and String.contains?(String.downcase(&1), words))
    )
  end

  defp own_first(groups, key), do: Enum.sort_by(groups, &(&1.key != key))

  defp look(true), do: "bg-[#edf7f1] text-[#177a53]"
  defp look(false), do: "bg-[#f2f1ec] text-[#5c5a54]"

  defp limit_text(%{read_only: true, calls_a_minute: calls}),
    do:
      gettext(
        "Limit: {$count} calls a minute. Read only: tools that change something are hidden from it.",
        count: calls
      )

  defp limit_text(%{calls_a_minute: calls}),
    do: gettext("Limit: {$count} calls a minute.", count: calls)
end
