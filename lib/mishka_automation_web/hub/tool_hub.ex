# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ToolHub do
  @moduledoc """
  "On the MCP hub" (#182), the hub's `:panel` part of one tool's page (`automation.tool`,
  `MishkaAutomation.Hooks.HubPage`): the groups of the hub that hold the tool, each its address on
  this site, and how agents called it through the hub in the last 24 hours (calls, answered,
  waiting for a person, refused), with a link to the hub's call log and its Try it.

  The groups come from the catalogue (`MishkaAutomation.Hub.Page.Facts.groups_of/2`, no query);
  the numbers are one aggregate of the site's hub calls of this tool
  (`MishkaAutomation.Hub.Numbers.of/3`), read after the page connects. A master on All sites sees
  every site's calls together (`MishkaAutomation.Hub.Numbers.scope/2`).

  Given the tool (`MishkaAutomation.Tools.of/1`) as `record` and
  `%{actor:, site_id:, origin:, closed?:}` as its context. A `closed?` tool (off here, or Never by a
  rule) names no address: no agent finds it, so the card says that instead.

  ## Test ids

  `tool-hub`, `tool-hub-group` (`data-key`), `tool-hub-group-search` (the group hands its tools
  through search, so an agent finds this one by search), `tool-hub-none`, `tool-hub-closed`, `tool-hub-number-<calls|answered|asked|refused>`,
  `tool-hub-open`, `tool-hub-open-to-anyone` (the tool is open to anyone, #188 stage 7), `tool-hub-try`, and `hub-tool-wire` (`data-wire`, the name a client that lists every
  tool sees, `MishkaAutomationWeb.Hub.Cells.wire_name/1`).
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Numbers
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCore.Localized

  @impl true
  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :part, :record, :context]))
      |> read_once()

    {:ok, new_socket}
  end

  defp read_once(%{assigns: %{numbers: _read}} = socket), do: socket

  defp read_once(%{assigns: %{record: %{name: name}, context: context}} = socket) do
    site_id = context[:site_id]
    scope = Numbers.scope(context[:actor], site_id)

    socket
    |> assign(groups: Facts.groups_of(name, site_id), origin: context[:origin] || "")
    |> MishkaGervaz.Messages.assign_async(:numbers, fn ->
      case Numbers.of(scope, tool: name) do
        {:ok, numbers} -> {:ok, %{numbers: numbers}}
        {:error, reason} -> {:error, reason}
      end
    end)
  end

  # Whether the catalogue declares the tool open to anyone (#188 stage 7); no query.
  defp open?(%{name: name}) when is_binary(name),
    do:
      Enum.any?(
        MishkaAutomation.Hub.Catalog.tools(),
        &(&1.name == name and &1.open_to == :anyone)
      )

  defp open?(_record), do: false

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        all_sites?: is_nil(assigns.context[:site_id]),
        closed?: assigns.context[:closed?] == true and assigns.groups != [],
        open?: open?(assigns.record)
      )

    ~H"""
    <div data-testid="tool-hub">
      <Frame.part
        title={gettext("On the MCP hub")}
        sub={
          gettext(
            "Outside agents find and call it through these addresses, as the person of their key, under this page's policy."
          )
        }
      >
        <div
          :if={@groups == []}
          class="mt-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] p-3 text-[12.5px] font-medium text-[#6f6d68]"
          data-testid="tool-hub-none"
        >
          {gettext("No group of the hub holds it: no installed extension declares this tool.")}
        </div>

        <div
          :if={@closed?}
          class="mt-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] p-3 text-[12.5px] font-medium text-[#6f6d68]"
          data-testid="tool-hub-closed"
        >
          {gettext("No agent finds or calls it here: it is off or Never. Its Policy tab says why.")}
        </div>

        <div :if={@groups != [] and not @closed?} class="mt-3 flex flex-wrap gap-2">
          <span
            :for={group <- @groups}
            class={[
              "inline-flex items-center gap-1.5 rounded-full border border-[#e3e1f8] bg-[#f4f3fd] px-2.5 py-1 text-[11.5px] font-semibold text-[#4b47c9]",
              Components.mono_font()
            ]}
            title={group.label}
            data-testid="tool-hub-group"
            data-key={group.key}
          >
            {Facts.address(@origin, group.path)}
            <span
              :if={group.mode == :search}
              class="font-sans text-[10.5px] font-bold text-[#6f6d68]"
              data-testid="tool-hub-group-search"
            >
              · {gettext("found by search")}
            </span>
          </span>
          <MishkaAutomationWeb.Hub.Cells.master_site :if={@all_sites?} />
        </div>

        <div
          :if={@open?}
          class="mt-3 rounded-xl border border-[#f3e2b8] bg-[#fdf8ec] p-3 text-[12.5px] font-medium text-[#6f5410]"
          data-testid="tool-hub-open-to-anyone"
        >
          {gettext(
            "Open to anyone: an MCP with no sign-in may hold it, on a site a master opened. It then reads only what the site's public pages show."
          )}
        </div>

        <MishkaAutomationWeb.Hub.Cells.wire_name
          :if={not @closed? and Enum.any?(@groups, &(&1.mode == :full))}
          name={@record.name}
        />

        <div class="mt-3.5 grid grid-cols-4 gap-2 max-[640px]:grid-cols-2">
          <div
            :for={{key, label} <- numbers()}
            class="rounded-xl border border-[#ecebe6] p-2.5"
            data-testid={"tool-hub-number-" <> Atom.to_string(key)}
          >
            <div class="text-[11px] font-semibold text-[#6f6d68]">{label}</div>
            <div class="mt-0.5 text-[18px] font-extrabold text-[#17161a]">
              {number(@numbers, key)}
            </div>
          </div>
        </div>

        <div class="mt-3.5 flex flex-wrap gap-2">
          <.link
            navigate={Routes.hub_path([])}
            class="text-[12.5px] font-bold text-[#4b47c9] hover:underline"
            data-testid="tool-hub-open"
          >
            {gettext("Open the hub's call log")}
          </.link>
          <.link
            :if={@groups != [] and not @closed?}
            navigate={Routes.hub_path(try: @record.name)}
            class="text-[12.5px] font-bold text-[#4b47c9] hover:underline"
            data-testid="tool-hub-try"
          >
            {gettext("Try it as an agent would")}
          </.link>
        </div>
      </Frame.part>
    </div>
    """
  end

  defp numbers do
    [
      calls: gettext("Calls, 24 hours"),
      answered: gettext("Answered"),
      asked: gettext("Waited for a person"),
      refused: gettext("Refused")
    ]
  end

  defp number(%{ok?: true, result: numbers}, key), do: Localized.number(Map.fetch!(numbers, key))
  defp number(%{failed: failed}, _key) when failed not in [nil, false], do: "—"
  defp number(_loading, _key), do: "…"
end
