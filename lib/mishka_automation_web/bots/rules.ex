# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Bots.Rules do
  @moduledoc """
  The rules a bot or a team keeps, on its page (#59, #58): each with who gave it, and "Take it away" with Undo. A rule is
  given with "Talk to it", as "A rule to keep".

  The page calls `attach/2` in `mount/3` with its `reload` and draws `card/1`.

  ## Test ids

  `bot-rules`, `bot-rule` (with `data-rule`), `bot-rule-take`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView, only: [attach_hook: 4]

  alias MishkaAutomation.{BotItem, BotRule, BotTeam, Scope}
  alias MishkaAutomation.Bots.{Page, Rules}
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomationWeb.Components
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.Socket

  @doc "Answers the card's button on the page, and its Undo; `reload` reads the page's facts again."
  @spec attach(Socket.t(), (Socket.t() -> Socket.t())) :: Socket.t()
  def attach(socket, reload) do
    socket
    |> attach_hook(:bot_rules, :handle_event, &pressed(&1, &2, &3, reload))
    |> attach_hook(:bot_rules_undo, :handle_info, &undone(&1, &2, reload))
  end

  defp pressed(
         "take_rule",
         %{"id" => id},
         %{assigns: %{may_write?: true, reader: person}} = socket,
         reload
       ) do
    with %BotRule{} = rule <- Page.rule(person, id),
         :ok <- Scope.destroy(rule, :take_away, person) do
      undo = {:bot_rule, rule.site_id, Map.take(rule, [:bot_id, :team_id, :text])}

      new_socket =
        socket
        |> reload.()
        |> Toast.push(:ok, gettext("The rule was taken away. The next wake is not told it."),
          undo: undo
        )

      {:halt, new_socket}
    else
      nil ->
        {:halt,
         socket |> reload.() |> Toast.push(:error, gettext("This rule is not here any more."))}

      {:error, error} ->
        {:halt,
         socket |> reload.() |> Toast.push(:error, Raised.refusal(error, "a rule of a bot"))}
    end
  end

  defp pressed(_event, _params, socket, _reload), do: {:cont, socket}

  defp undone(
         {:toast_undo, {:bot_rule, site_id, params}},
         %{assigns: %{may_write?: true, reader: person}} = socket,
         reload
       ) do
    case Scope.create(BotRule, :keep, params, person, site_id) do
      {:ok, _rule} ->
        {:halt, socket |> reload.() |> Toast.push(:ok, gettext("The rule holds again."))}

      {:error, error} ->
        {:halt, Toast.push(socket, :error, Raised.refusal(error, "a rule of a bot"))}
    end
  end

  defp undone(_message, socket, _reload), do: {:cont, socket}

  @doc "What a page says once `item` was sent with \"Talk to it\"."
  @spec sent(BotItem.t()) :: String.t()
  def sent(%{kind: :rule}), do: gettext("The rule is kept. It holds from the next wake on.")
  def sent(%{wake: true}), do: gettext("Sent. The answer comes here and in your notifications.")
  def sent(_later), do: gettext("Sent. It reads it when something else wakes it.")

  attr(:record, :map, required: true)
  attr(:user, :map, required: true)

  @doc "The rules of `record`, a bot or a team."
  def card(assigns) do
    assigns =
      assign(assigns,
        rules: assigns.record |> Rules.all() |> named(assigns.user),
        may_write?: Page.may_write?(assigns.user) and is_nil(assigns.record.archived_at),
        team?: is_struct(assigns.record, BotTeam)
      )

    ~H"""
    <Components.card
      title={gettext("Rules it keeps")}
      icon="info"
      sub={gettext("Every wake is told them before the message it woke for.")}
    >
      <ul class="m-0 flex list-none flex-col gap-2 p-0" data-testid="bot-rules">
        <li
          :for={rule <- @rules}
          class="flex items-start justify-between gap-2.5 rounded-[10px] border border-[#f0efea] px-3 py-2.5"
          data-testid="bot-rule"
          data-rule={rule.id}
        >
          <div class="min-w-0">
            <p class="m-0 text-[12.5px] font-medium whitespace-pre-line text-[#17161a] [overflow-wrap:anywhere]">
              {rule.text}
            </p>
            <p class="mt-1 mb-0 text-[11.5px] font-medium text-[#6f6d68]">
              {said(rule, @team?)}
            </p>
          </div>
          <Components.action_button
            :if={@may_write?}
            icon="x"
            class="h-7! w-7! justify-center px-0!"
            phx-click="take_rule"
            phx-value-id={rule.id}
            aria-label={gettext("Take the rule away: {$rule}", rule: String.slice(rule.text, 0, 60))}
            title={gettext("Take this rule away")}
            data-testid="bot-rule-take"
          />
        </li>
      </ul>
      <p :if={@rules == []} class="m-0 text-xs font-medium text-[#6f6d68]">
        {gettext("No rule yet. Give one with Talk to it, as A rule to keep.")}
      </p>
    </Components.card>
    """
  end

  defp named(rules, user),
    do: Ash.load!(rules, :by_name, actor: user, tenant: user.site_id, authorize?: false)

  defp said(%{team_id: team_id} = rule, false) when is_binary(team_id),
    do: gettext("{$by} · for the whole team", by: by(rule))

  defp said(rule, _team?), do: by(rule)

  defp by(%{by_name: name}) when is_binary(name), do: gettext("Given by {$name}", name: name)
  defp by(_rule), do: gettext("Given by a person who is gone")
end
