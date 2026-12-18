# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.RowRules do
  @moduledoc """
  The Rules tab of one MCP's page and of one key's page (#193, stage 8; `automation.hub.mcp` and
  `automation.hub.client`, key `rules`): one rules table (`MishkaAutomation.HubRowRule`, the hub
  page's table for one row) with the row's own rules first, Read only among them when it is on,
  and the site's, All sites' and the extensions' folded under one row, then how many tools the
  MCP really gets once every rule is read (`MishkaAutomation.Hub.Rules.verdict/4`, the same
  answer the door gives).

  For the hub's manage area on a made MCP or a live key: **Add a rule** (`hub_row_rule_new`, the
  page opens `MishkaAutomationWeb.Hub.RuleWindow` for the row) and **Take away** on a row of its
  own (`hub_row_rule_ask_remove`, the page asks why and says the rule is removed for good: a
  row's rules are still a list on the row, with no Archived tab and no Edit until they move to
  `MishkaAutomation.HubRule`, TODO #193). A built-in MCP is read only: its rules come
  with the site (`MishkaAutomation.Hub.Group`). Adding never loosens; taking away asks why, kept
  on the row's announcement (a key's `scope_why`). After either, the page reads the table again.

  ## Test ids

  `hub-row-rules` (`data-row`), `hub-row-rule-add`, `hub-row-rules-table` (the table's cells are
  `MishkaAutomationWeb.Hub.RuleCells`'), `hub-row-rules-gets` (`data-count`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Catalog, Group, Rules}
  alias MishkaAutomation.Hub.Rules.Row
  alias MishkaAutomation.{HubClient, HubRowRule}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Hub.{McpWindow, RuleWindow}
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaGervaz.Toast

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"

  @doc "The Rules tab of one MCP (`record` is its `MishkaAutomation.Hub.Page.McpPage` map)."
  def mcp(assigns) do
    view = assigns.record

    assigns
    |> assign(
      row: "mcp",
      scope: "mcp:" <> (view.site_id || "") <> ":" <> view.key,
      editable?: not view.built_in? and McpWindow.manage?(assigns.context[:actor]),
      gets: gets(view.site_id, assigns.context[:actor], view.group)
    )
    |> tab()
  end

  @doc "The Rules tab of one key or sign-in (`record` is its `MishkaAutomation.HubClient`)."
  def key(assigns) do
    client = assigns.record

    assigns
    |> assign(
      row: "key",
      scope: "key:" <> client.id,
      editable?: is_nil(client.revoked_at) and McpWindow.manage?(assigns.context[:actor]),
      gets: nil
    )
    |> tab()
  end

  @doc "The id of the Rules tab's table, the one the page reads again after a change."
  @spec table_id() :: String.t()
  def table_id, do: "hub-row-rules-table"

  defp refreshed(socket) do
    Phoenix.LiveView.send_update(MishkaGervaz.Table.Web.Live,
      id: table_id(),
      gervaz_refresh: true
    )

    socket
  end

  # How many of the MCP's tools an agent on it gets, from the verdict with no key's own rules.
  defp gets(nil, _actor, _group), do: nil
  defp gets(_site_id, _actor, nil), do: nil

  defp gets(site_id, actor, %Group{} = group) do
    set = Rules.of(site_id)
    tools = site_id |> Catalog.site_tools(actor) |> Catalog.held(group)
    Enum.count(tools, &Rules.open?(Rules.verdict(set, &1, nil, group)))
  end

  defp tab(assigns) do
    ~H"""
    <section class={[card(), "p-5"]} data-testid="hub-row-rules" data-row={@row}>
      <div class="flex flex-wrap items-start justify-between gap-3">
        <div class="min-w-0">
          <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Rules")}
          </h2>
          <p class="m-0 mt-[3px] text-xs font-medium text-[#6f6d68]">
            {(@row == "mcp" &&
                gettext(
                  "What agents on this MCP may do, on top of the site's rules. The strictest rule wins; a rule only takes away."
                )) ||
              gettext(
                "What this key may do, on top of its MCP's and the site's rules. The strictest rule wins; a rule only takes away."
              )}
          </p>
        </div>
        <Components.action_button
          :if={@editable?}
          variant={:primary}
          icon="plus"
          phx-click="hub_row_rule_new"
          class="whitespace-nowrap max-[640px]:h-11"
          data-testid="hub-row-rule-add"
        >
          {gettext("Add a rule")}
        </Components.action_button>
      </div>

      <div
        :if={@gets}
        class="mt-3 rounded-lg bg-[#f7f6f2] px-3 py-2 text-xs font-semibold text-[#3a382f]"
        data-testid="hub-row-rules-gets"
        data-count={@gets}
      >
        {gettext(
          ".input {$count :number}\n.match $count\none {{An agent on it gets 1 tool once every rule is read.}}\n* {{An agent on it gets {$count} tools once every rule is read.}}",
          count: @gets
        )}
      </div>

      <div class="mt-3" data-testid="hub-row-rules-table">
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={table_id()}
          resource={HubRowRule}
          current_user={@context[:actor]}
          filters={%{scope: @scope}}
        />
      </div>
    </section>
    """
  end

  defp card, do: @card

  ## The presses, for the two pages

  @doc "Opens the Rules window for the page's row (`target/1`), a new form each time."
  @spec open(Phoenix.LiveView.Socket.t(), String.t() | nil) :: Phoenix.LiveView.Socket.t()
  def open(socket, nil), do: socket

  def open(socket, target) do
    case McpWindow.manage?(socket.assigns.current_user) do
      true ->
        socket
        |> assign(:rule_target, target)
        |> update(:form_round, &(&1 + 1))
        |> Windows.open(RuleWindow.id())

      false ->
        socket
    end
  end

  @doc "Closes the Rules window, after a save (with its toast) or a cancel."
  @spec closed(Phoenix.LiveView.Socket.t(), :saved | :cancelled) :: Phoenix.LiveView.Socket.t()
  def closed(socket, outcome) do
    new_socket =
      socket
      |> Windows.close(RuleWindow.id())
      |> assign(:rule_target, nil)

    case outcome do
      :saved ->
        new_socket
        |> refreshed()
        |> Toast.push(:ok, gettext("The rule was added. It holds from the next call."))

      :cancelled ->
        new_socket
    end
  end

  @doc "Asks why before the rule `id` is taken away; the answer comes back as `hub_row_rule_remove`."
  @spec ask_remove(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def ask_remove(socket, id) do
    confirm = [
      title: gettext("Take this rule away?"),
      body:
        gettext(
          "It is removed for good: the rules of one MCP or one key have no Archived list yet, so to bring it back, add it again. Agents on it get more freedom with what it covers, from their next call. Why is kept with the change."
        ),
      tone: :danger,
      confirm_label: gettext("Remove it for good"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("It may start runs again"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, nil, "hub_row_rule_remove", %{"id" => id})
  end

  @doc "Takes the rule `id` away from the page's row `target`, with `reason`, and says how it went."
  @spec remove(Phoenix.LiveView.Socket.t(), String.t() | nil, String.t(), String.t() | nil) ::
          Phoenix.LiveView.Socket.t()
  def remove(socket, target, id, reason) do
    result =
      case target do
        "mcp:" <> row -> Row.remove(socket.assigns.current_user, {:mcp, row}, id, reason)
        "key:" <> row -> Row.remove(socket.assigns.current_user, {:key, row}, id, reason)
        nil -> {:error, :no_row}
      end

    case result do
      {:ok, _row} ->
        socket
        |> refreshed()
        |> Toast.push(
          :ok,
          gettext("The rule was taken away. It no longer holds from the next call.")
        )

      {:error, _error} ->
        Toast.push(
          socket,
          :error,
          gettext("It could not be taken away. Say why, then try again.")
        )
    end
  end

  @doc ~s(The row the page's Rules window adds to: `"mcp:<id>"` or `"key:<id>"`, or nil.)
  @spec target(map() | struct()) :: String.t() | nil
  def target(%HubClient{id: id}), do: "key:" <> id
  def target(%{record: %{id: id}, built_in?: false}), do: "mcp:" <> id
  def target(_view), do: nil
end
