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

  For the hub's manage area on a made MCP or a live key, as on the hub page's own table: **Add a
  rule** (`hub_row_rule_new`, the page opens `MishkaAutomationWeb.Hub.RuleWindow` for the row),
  and on a rule of its own **Edit** (`hub_row_rule_edit`), **Take away** (`hub_row_rule_ask_remove`,
  the page asks why; the rule waits under Archived), and under Archived **Restore**
  (`hub_row_rule_restore`) and **Delete permanently** (`hub_row_rule_ask_permanent_destroy`). The
  rules are rows of `MishkaAutomation.HubRule` (`MishkaAutomation.Hub.Rules.Row`), so each
  change keeps a line of the activity log with why. A built-in MCP is read only: its rules come
  with the site (`MishkaAutomation.Hub.Group`). After a change, the page reads the table again.

  A page hands each press to `act/4` (the table's row actions) or to `remove/4` and
  `permanent_destroy/3` (the answers of their questions), with the row's `target/1`.

  ## Test ids

  `hub-row-rules` (`data-row`), `hub-row-rule-add`, `hub-row-rules-table` (the table's cells are
  `MishkaAutomationWeb.Hub.RuleCells`'), `hub-row-rules-gets` (`data-count`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Catalog, Group, Rules}
  alias MishkaAutomation.Hub.Rules.{Kept, Row}
  alias MishkaAutomation.{HubClient, HubRowRule}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Hub.{McpWindow, RuleWindow}
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaGervaz.{Errors, Toast}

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
          fixed_filters={%{scope: @scope}}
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

  def open(socket, target), do: opened(socket, target, nil)

  defp opened(socket, target, rule) do
    case McpWindow.manage?(socket.assigns.current_user) do
      true ->
        socket
        |> assign(rule_target: target, rule_edit: rule)
        |> update(:form_round, &(&1 + 1))
        |> Windows.open(RuleWindow.id())

      false ->
        socket
    end
  end

  @doc """
  Answers a press on a row of the Rules table (`{:row_action, event, %{"id" => id}}`) for the
  page's row `target`: Edit opens the window on the rule, Take away and Delete permanently ask
  first, Restore puts it back.
  """
  @spec act(Phoenix.LiveView.Socket.t(), String.t() | nil, String.t(), String.t()) ::
          Phoenix.LiveView.Socket.t()
  def act(socket, nil, _event, _id), do: socket
  def act(socket, _target, "hub_row_rule_ask_remove", id), do: ask_remove(socket, id)

  def act(socket, _target, "hub_row_rule_ask_permanent_destroy", id),
    do: ask_permanent_destroy(socket, id)

  def act(socket, target, "hub_row_rule_edit", id) do
    case Kept.find(row(target), id, elem(row(target), 0)) do
      {:ok, rule} ->
        opened(socket, "rule:" <> id <> ":" <> target, rule)

      :error ->
        Toast.push(socket, :error, gettext("This rule cannot be changed here."))
    end
  end

  def act(socket, target, "hub_row_rule_restore", id) do
    case Row.restore(socket.assigns.current_user, row(target), id) do
      :ok ->
        socket
        |> refreshed()
        |> Toast.push(:ok, gettext("The rule is back. Agents read it on their next call."))

      {:error, _error} ->
        Toast.push(socket, :error, gettext("It could not be put back."))
    end
  end

  def act(socket, _target, _event, _id), do: socket

  defp row("mcp:" <> id), do: {:mcp, id}
  defp row("key:" <> id), do: {:key, id}

  @doc "Closes the Rules window, after a save (with its toast) or a cancel."
  @spec closed(Phoenix.LiveView.Socket.t(), :saved | :cancelled) :: Phoenix.LiveView.Socket.t()
  def closed(socket, outcome) do
    said =
      case socket.assigns[:rule_edit] do
        nil -> gettext("The rule was added. It holds from the next call.")
        _rule -> gettext("The rule was changed. It holds from the next call.")
      end

    new_socket =
      socket
      |> Windows.close(RuleWindow.id())
      |> assign(rule_target: nil, rule_edit: nil)

    case outcome do
      :saved ->
        new_socket
        |> refreshed()
        |> Toast.push(:ok, said)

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
          "Agents on it get more freedom with what it covers, from their next call. It waits under Archived, where it can be restored. The activity log keeps who took it away and why."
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

  @doc """
  Takes the rule `id` away from the page's row `target`, with `reason`, and says how it went. A
  why the activity line refuses (over 500 characters) asks again with the typed text and the
  sentence under it, as the Add window says it.
  """
  @spec remove(Phoenix.LiveView.Socket.t(), String.t() | nil, String.t(), String.t() | nil) ::
          Phoenix.LiveView.Socket.t()
  def remove(socket, nil, _id, _reason), do: socket

  def remove(socket, target, id, reason) do
    case Row.remove(socket.assigns.current_user, row(target), id, reason) do
      :ok ->
        socket
        |> refreshed()
        |> Toast.push(
          :ok,
          gettext(
            "The rule was taken away. Agents read it on their next call. It waits under Archived, where it can be restored."
          )
        )

      {:error, error} ->
        case why_refused(error) do
          nil ->
            Toast.push(socket, :error, refused(error))

          message ->
            socket
            |> ask_remove(id)
            |> update(:question, &%{&1 | typed: reason, error: message})
        end
    end
  end

  # Why this person may not take it away, in the rule's own words when it says so.
  defp refused(%Ash.Error.Invalid{errors: errors}) do
    case Enum.find(errors, &(Map.get(&1, :field) == :rule)) do
      %{message: message} when is_binary(message) -> message
      _none -> gettext("It could not be taken away. Say why, then try again.")
    end
  end

  defp refused(_error), do: gettext("It could not be taken away. Say why, then try again.")

  # A why the line refuses (too long), in the words the Add window uses under its field; nil for
  # any other refusal.
  defp why_refused(%Ash.Error.Invalid{errors: errors}) do
    case Enum.find(errors, &(Map.get(&1, :field) == :reason)) do
      nil ->
        nil

      %{vars: vars} = error ->
        case vars[:max] do
          max when is_integer(max) ->
            "must be %{count} characters or fewer"
            |> Errors.translate_error(count: max)
            |> Errors.label_message(gettext("Why"))

          nil ->
            Errors.extract_error_message(error)
        end
    end
  end

  defp why_refused(_error), do: nil

  @doc "Asks before the archived rule `id` is deleted for good; the answer comes back as `hub_row_rule_permanent_destroy`."
  @spec ask_permanent_destroy(Phoenix.LiveView.Socket.t(), String.t()) ::
          Phoenix.LiveView.Socket.t()
  def ask_permanent_destroy(socket, id) do
    confirm = [
      title: gettext("Permanently delete this rule?"),
      body:
        gettext(
          "This cannot be taken back. It is archived, so no agent reads it now; the activity log keeps its lines."
        ),
      tone: :danger,
      confirm_label: gettext("Delete permanently")
    ]

    Ask.ask(socket, confirm, nil, "hub_row_rule_permanent_destroy", %{"id" => id})
  end

  @doc "Deletes the archived rule `id` of the page's row `target` for good, and says how it went."
  @spec permanent_destroy(Phoenix.LiveView.Socket.t(), String.t() | nil, String.t()) ::
          Phoenix.LiveView.Socket.t()
  def permanent_destroy(socket, nil, _id), do: socket

  def permanent_destroy(socket, target, id) do
    case Row.permanent_destroy(socket.assigns.current_user, row(target), id) do
      :ok ->
        socket
        |> refreshed()
        |> Toast.push(:ok, gettext("The archived rule is deleted permanently."))

      {:error, _error} ->
        Toast.push(socket, :error, gettext("It could not be deleted permanently."))
    end
  end

  @doc ~s(The row the page's Rules window adds to: `"mcp:<id>"` or `"key:<id>"`, or nil.)
  @spec target(map() | struct()) :: String.t() | nil
  def target(%HubClient{id: id}), do: "key:" <> id
  def target(%{record: %{id: id}, built_in?: false}), do: "mcp:" <> id
  def target(_view), do: nil
end
