# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Alert.Deliver do
  @moduledoc """
  Where an alert goes when it tells (`MishkaAutomation.Alert.Watch.tell/3`): each of its
  `deliver` targets, in order.

    * `"bell"`: the people's bell (`MishkaCmsCore.Notify`), with a link to the Control room's log
      kept to the alert's rule;
    * `"card"`: a decision card on Decisions for the alert's people
      (`MishkaAutomation.Wait :open_alert`), with the alert's words and the same link. It ends
      after the site's card time (`automation.cards.ends_after`) and is reminded as any card;
      answering it closes it, and nothing else follows;
    * any other target: the installer event `"automation:alert:deliver"` (`event/0`), so a plugin
      adds a target (a chat, a pager) with no change here.

  ## A plugin's target

  The event is run once per target with `%{alert:, target:, message:, delivered: false,
  targets: []}`; the hook whose target it is sends the message and answers `delivered: true`.
  `message` is `%{title:, body:, link:}`. To be offered in the alert's form, the same hook adds
  `%{key:, label:}` to `targets` when it is run with no alert (`targets/0`):

      defmodule MyPlugin.AlertTarget do
        use MishkaInstaller.Event.Hook, event: "automation:alert:deliver"

        @impl true
        def call(%{alert: nil, targets: targets} = state),
          do: {:reply, %{state | targets: [%{key: "my_chat", label: "My chat"} | targets]}}

        def call(%{target: "my_chat", message: message} = state) do
          MyPlugin.Chat.send(message.title, message.body)
          {:reply, %{state | delivered: true}}
        end

        def call(state), do: {:reply, state}
      end

  A target no plugin delivers is skipped with one log line, and the form names it "Needs a
  plugin". The design's chat targets (`"slack"`, `"telegram"`) are offered that way until a plugin
  adds them.

  ## Telemetry

    * `[:mishka_cms, :automation_alert, :delivered]` for each target, with the measurement
      `:count` (1) and the metadata `:alert_id`, `:site_id`, `:target` and `:outcome`
      (`:delivered` or `:skipped`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  alias MishkaAutomation.Decisions.Settings
  alias MishkaAutomation.Resources.Changes.Helpers

  @event MishkaAutomation.Events.alert_deliver()
  @delivered [:mishka_cms, :automation_alert, :delivered]
  @own ["bell", "card"]
  @chats ["slack", "telegram"]

  @doc "The installer event a plugin adds a target on."
  @spec event() :: String.t()
  def event, do: @event

  @doc "The telemetry event of a target told, see the moduledoc."
  @spec delivered_event() :: [atom()]
  def delivered_event, do: @delivered

  @doc "The targets Automation delivers itself: the bell and a decision card."
  @spec own() :: [String.t()]
  def own, do: @own

  @doc """
  Every target the form offers, each `%{key:, label:, plugin?:, needs_plugin?:}`: the bell, a
  decision card, the ones installed plugins add, and the design's chats no plugin adds yet.
  """
  @spec targets() :: [map()]
  def targets do
    added = added()
    keys = MapSet.new(added, & &1.key)

    chats =
      for key <- @chats,
          not MapSet.member?(keys, key),
          do: %{key: key, label: chat_label(key), plugin?: true, needs_plugin?: true}

    [
      %{key: "bell", label: gettext("In their bell"), plugin?: false, needs_plugin?: false},
      %{key: "card", label: gettext("A decision card"), plugin?: false, needs_plugin?: false}
    ] ++ added ++ chats
  end

  defp added do
    case MishkaInstaller.Event.Hook.call(@event, %{
           alert: nil,
           target: nil,
           message: nil,
           delivered: false,
           targets: []
         }) do
      %{targets: targets} when is_list(targets) ->
        for %{key: key} = target <- targets, is_binary(key), key not in @own do
          %{
            key: key,
            label: to_string(Map.get(target, :label, key)),
            plugin?: true,
            needs_plugin?: false
          }
        end
        |> Enum.uniq_by(& &1.key)

      _nothing ->
        []
    end
  end

  defp chat_label("slack"), do: gettext("Slack")
  defp chat_label("telegram"), do: gettext("Telegram")

  @doc "The targets of `keys` no installed plugin delivers: the ones the form says need a plugin."
  @spec needs_plugin([String.t()]) :: [String.t()]
  def needs_plugin(keys) do
    known = MapSet.new(added(), & &1.key)
    Enum.reject(keys, &(&1 in @own or MapSet.member?(known, &1)))
  end

  @doc "A target's name in words, as the form and the Control room say it."
  @spec label(String.t()) :: String.t()
  def label(key) do
    case Enum.find(targets(), &(&1.key == key)) do
      %{label: label} -> label
      nil -> key
    end
  end

  @doc """
  Sends `message` (`%{title:, body:, link:}`) to each of the alert's targets (see the moduledoc).
  """
  @spec deliver(map(), map()) :: :ok
  def deliver(alert, message) do
    for target <- targets_of(alert), do: told(alert, target, send_to(target, alert, message))
    :ok
  end

  defp targets_of(%{deliver: [_ | _] = targets}), do: Enum.uniq(targets)
  defp targets_of(_alert), do: ["bell"]

  defp send_to("bell", alert, message) do
    MishkaCmsCore.Notify.deliver(
      %{
        type: "automation:control:alert",
        title: message.title,
        body: message.body,
        icon: "hero-bell",
        link: message.link,
        source: "mishka_automation"
      },
      users: alert.people,
      site_id: alert.site_id
    )

    :delivered
  end

  defp send_to("card", alert, message) do
    case open_card(alert, message) do
      {:ok, _card} ->
        :delivered

      {:error, error} ->
        Logger.warning("An alert could not open its decision card: #{inspect(error, limit: 8)}")
        :skipped
    end
  end

  defp send_to(target, alert, message) do
    state = %{alert: alert, target: target, message: message, delivered: false, targets: []}

    case MishkaInstaller.Event.Hook.call(@event, state) do
      %{delivered: true} ->
        :delivered

      _nobody ->
        Logger.warning(
          ~s(The alert "#{alert.name}" was not sent to "#{target}": no installed plugin delivers it.)
        )

        :skipped
    end
  end

  defp told(alert, target, outcome) do
    :telemetry.execute(@delivered, %{count: 1}, %{
      alert_id: alert.id,
      site_id: alert.site_id,
      target: target,
      outcome: outcome
    })
  end

  @doc """
  Opens the alert's decision card: for its people, with `message`'s words, ending after the
  site's card time.
  """
  @spec open_card(map(), map()) :: {:ok, map()} | {:error, term()}
  def open_card(alert, message) do
    now = DateTime.utc_now()
    defaults = Settings.get(alert.site_id)
    until = DateTime.add(now, defaults.ends_after * 3600, :second)
    people = Enum.map(alert.people, &("user:" <> &1))

    card = %{
      "kind" => "approval",
      "prompt" => message.body,
      "title" => String.slice(message.title, 0, 160),
      "subject" => message.body,
      "body" => message.body,
      "chips" => [gettext("Alert")],
      "next" => [],
      "back_to" => [],
      "may_send_back" => false,
      "why" =>
        gettext(
          "An alert went over its line. Answering the card closes it; nothing else follows."
        ),
      "card_class" => "alert",
      "alert_id" => alert.id,
      "alert_name" => alert.name,
      "link" => message.link,
      "answered_by" => people,
      "expires_at" => until
    }

    MishkaAutomation.Wait
    |> Ash.Changeset.for_create(
      :open_alert,
      %{
        decision: card,
        title: card["title"],
        asked: people,
        until: until,
        remind_at: Helpers.remind_at(now, defaults)
      },
      tenant: alert.site_id,
      authorize?: false
    )
    |> Ash.create()
  end
end
