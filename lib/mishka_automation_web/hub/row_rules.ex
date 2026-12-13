# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.RowRules do
  @moduledoc """
  The Rules tab of one MCP's page and of one key's page (#193, stage 8; `automation.hub.mcp` and
  `automation.hub.client`, key `rules`): the rules kept on that row, Read only first when it is
  on, each with what it does, what it covers and its line, then how many tools the MCP or key
  really gets once every rule is read (`MishkaAutomation.Hub.Rules.verdict/4`, the same answer
  the door gives).

  For the hub's manage area on a made MCP or a live key: **Add a rule** (`hub_row_rule_new`, the
  page opens `MishkaAutomationWeb.Hub.RuleWindow` for the row) and **Take away**
  (`hub_row_rule_ask_remove`, the page asks why). A built-in MCP is read only: its rules come
  with the site (`MishkaAutomation.Hub.Group`). Adding never loosens; taking away asks why, kept
  on the row's announcement (a key's `scope_why`).

  ## Test ids

  `hub-row-rules` (`data-row`), `hub-row-rule` (`data-cap`, `data-tool`), `hub-row-rule-read-only`,
  `hub-row-rule-add`, `hub-row-rule-remove`, `hub-row-rules-empty`, `hub-row-rules-gets`
  (`data-count`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Catalog, Group, Rules}
  alias MishkaAutomation.Hub.Page.Agent
  alias MishkaAutomation.Hub.Rules.Row
  alias MishkaAutomation.HubClient
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Hub.{McpWindow, RuleWindow}
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaGervaz.Toast

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"

  @doc "The Rules tab of one MCP (`record` is its `MishkaAutomation.Hub.Page.McpPage` map)."
  def mcp(assigns) do
    view = assigns.record
    rules = (view.group && Rules.of_group(view.group)) || []

    assigns
    |> assign(
      row: "mcp",
      rules: own(rules, :mcp),
      read_only?: view.reads_only,
      editable?: not view.built_in? and McpWindow.manage?(assigns.context[:actor]),
      gets: gets(view.site_id, view.tools, view.group)
    )
    |> tab()
  end

  @doc "The Rules tab of one key or sign-in (`record` is its `MishkaAutomation.HubClient`)."
  def key(assigns) do
    client = assigns.record

    assigns
    |> assign(
      row: "key",
      rules: Rules.from_kept(client.rules, :key),
      read_only?: client.read_only,
      editable?: is_nil(client.revoked_at) and McpWindow.manage?(assigns.context[:actor]),
      gets: nil
    )
    |> tab()
  end

  # The rules of the row itself: an MCP's group lends its "Read only", drawn as the first line.
  defp own(rules, source), do: Enum.filter(rules, &(&1.source == source and is_binary(&1.id)))

  # How many of the MCP's tools an agent on it gets, from the verdict with no key's own rules.
  defp gets(nil, _tools, _group), do: nil
  defp gets(_site_id, _tools, nil), do: nil

  defp gets(site_id, _tools, %Group{} = group) do
    set = Rules.of(site_id)
    tools = site_id |> Catalog.site_tools() |> Catalog.held(group)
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
          phx-click="hub_row_rule_new"
          data-testid="hub-row-rule-add"
        >
          <Components.glyph name="plus" size={14} />{gettext("Add a rule")}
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

      <div class="mt-3 flex flex-col">
        <div
          :if={@read_only?}
          class="grid grid-cols-[120px_minmax(0,1fr)_110px] items-center gap-3 border-b border-[#f0efea] py-2 text-xs"
          data-testid="hub-row-rule-read-only"
        >
          <span>
            <span class="rounded-full bg-[#eef1fb] px-2 py-0.5 text-[11px] font-bold text-[#3d55b8]">
              {gettext("Read only")}
            </span>
          </span>
          <span class="text-[#3a382f]">
            {gettext("Only the tools that read. Change it with Edit or Change its access.")}
          </span>
          <span></span>
        </div>
        <div
          :for={rule <- @rules}
          class="grid grid-cols-[120px_minmax(0,1fr)_110px] items-center gap-3 border-b border-[#f0efea] py-2 text-xs last:border-b-0"
          data-testid="hub-row-rule"
          data-cap={rule.cap}
          data-tool={rule.tool}
        >
          <span>
            <span class="rounded-full bg-[#fbeef1] px-2 py-0.5 text-[11px] font-bold text-[#a23a52]">
              {Agent.cap_text(rule.cap)}
            </span>
          </span>
          <span class="min-w-0 text-[#3a382f]">
            <span class={[Components.mono_font(), "font-semibold text-[#17161a]"]}>
              {(rule.tool == "*" && gettext("Every tool")) || rule.tool}
            </span>
            <span :if={rule.line} class="block text-[#6f6d68]">
              {Gettext.gettext(MishkaCmsCore.Gettext, rule.line)}
            </span>
          </span>
          <span class="text-right">
            <Components.action_button
              :if={@editable?}
              phx-click="hub_row_rule_ask_remove"
              phx-value-id={rule.id}
              data-testid="hub-row-rule-remove"
            >
              {gettext("Take away")}
            </Components.action_button>
          </span>
        </div>
        <div
          :if={@rules == [] and not @read_only?}
          class="mt-1 rounded-lg border border-dashed border-[#e4e2dc] p-3 text-[11.5px] font-medium text-[#6f6d68]"
          data-testid="hub-row-rules-empty"
        >
          {gettext("No rule of its own. The site's rules and each tool's choice hold.")}
        </div>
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
        Toast.push(new_socket, :ok, gettext("The rule was added. It holds from the next call."))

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
          "Agents on it get more freedom with what it covers, from their next call. Why is kept with the change."
        ),
      tone: :danger,
      confirm_label: gettext("Take it away"),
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
        Toast.push(
          socket,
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
