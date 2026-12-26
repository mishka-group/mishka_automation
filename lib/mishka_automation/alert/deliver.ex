# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Alert.Deliver do
  @moduledoc """
  Where an alert goes when it tells (`MishkaAutomation.Alert.Watch.tell/3`): each of its
  `deliver` targets, in order.

    * `"bell"`: the people's bell (`MishkaCmsCore.Notify`), with a link to the Control room's log
      kept to the alert's rule, its level the notification's severity (`:error` for errors only,
      `:warn` for warnings and errors), so its row is tinted and opened as that level;
    * `"card"`: a decision card on Decisions for the alert's people
      (`MishkaAutomation.Wait :open_alert`), with the alert's words and the same link. It ends
      after the site's card time (`automation.cards.ends_after`) and is reminded as any card;
      answering it closes it, and nothing else follows. A message with `:cards` (an alert on
      receipts, `MishkaAutomation.Alert.OnReceipts`) opens each of those instead, with its
      `:subject`, less one whose `:failure` already has a card open for the alert;
    * any other target: the installer event `"automation:alert:deliver"` (`event/0`), so a plugin
      adds a target (a chat, a pager) with no change here.

  ## A plugin's target

  The event is run once per target with `%{alert:, target:, message:, delivered: false,
  targets: [], site_id:, actor:}`; the hook whose target it is sends the message and answers
  `delivered: true`. `message` is `%{title:, body:, link:}`. To be offered in the alert's form, the
  same hook adds `%{key:, label:}` to `targets` when it is run with no alert (`targets/2`), for the
  site `site_id` (nil for none) and what `actor` may see there (`:system` when a stored alert is
  read, which already names its targets).

  The rooms of the site's chats are such targets (`MishkaAutomation.Hooks.ChatAlerts`).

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

  The form offers the bell, a decision card and the targets the installed plugins add, read from
  mishka_installer's registry of the event's hooks each time (`targets/0`), the same registry
  every Automation plugin is read from (`MishkaAutomation.Plugins`), so a plugin removed is no
  longer offered; nothing else is offered. A new alert names only targets offered now
  (`MishkaAutomation.Resources.Validations.DeliverTargets`). A stored alert whose target lost its
  plugin still loads and is still checked: that target is skipped with one log line, and its
  drawer names it "Needs a plugin" (`needs_plugin/1`).

  ## Telemetry

    * `[:mishka_cms, :automation_alert, :delivered]` for each target, with the measurement
      `:count` (1) and the metadata `:alert_id`, `:site_id`, `:target` and `:outcome`
      (`:delivered` or `:skipped`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias MishkaAutomation.Decisions.Settings
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Resources.Changes.Helpers

  @event MishkaAutomation.Events.alert_deliver()
  @delivered [:mishka_cms, :automation_alert, :delivered]
  @own ["bell", "card"]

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
  Every target the form offers `actor` on the site `site_id`, each `%{key:, label:, plugin?:}`: the
  bell, a decision card, then the ones installed plugins add, in the order of their hooks.
  """
  @spec targets(String.t() | nil, map() | :system | nil) :: [map()]
  def targets(site_id \\ nil, actor \\ :system) do
    [
      %{key: "bell", label: gettext("In their bell"), plugin?: false},
      %{key: "card", label: gettext("A decision card"), plugin?: false}
    ] ++ added(site_id, actor)
  end

  defp added(site_id, actor) do
    case MishkaInstaller.Event.Hook.call(@event, %{
           alert: nil,
           target: nil,
           message: nil,
           delivered: false,
           targets: [],
           site_id: site_id,
           actor: actor
         }) do
      %{targets: targets} when is_list(targets) ->
        for %{key: key} = target <- targets, is_binary(key), key not in @own do
          %{key: key, label: to_string(Map.get(target, :label, key)), plugin?: true}
        end
        |> Enum.uniq_by(& &1.key)

      _nothing ->
        []
    end
  end

  @doc """
  The targets of `keys` that nothing delivers on the site `site_id`, of those `actor` may see: the
  ones the drawer says need a plugin. Nothing is asked for the bell and a card alone.
  """
  @spec needs_plugin([String.t()], String.t() | nil, map() | :system | nil) :: [String.t()]
  def needs_plugin(keys, site_id \\ nil, actor \\ :system) do
    case Enum.reject(keys, &(&1 in @own)) do
      [] ->
        []

      others ->
        known = site_id |> added(actor) |> MapSet.new(& &1.key)
        Enum.reject(others, &MapSet.member?(known, &1))
    end
  end

  @doc "The names of the targets of `keys` in words on the site `site_id`, with whether each is there."
  @spec named([String.t()], String.t() | nil) :: [{String.t(), boolean()}]
  def named(keys, site_id) do
    known = site_id |> targets() |> Map.new(&{&1.key, &1.label})
    for key <- keys, do: {Map.get(known, key, key), is_map_key(known, key)}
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
        severity: severity(alert),
        link: message.link,
        source: "mishka_automation"
      },
      users: alert.people,
      site_id: alert.site_id
    )

    :delivered
  end

  defp send_to("card", alert, %{cards: cards}) do
    open = open_failures(alert)
    cards = Enum.reject(cards, &told_already?(&1, alert.people, open))

    case Enum.uniq(for card <- cards, do: send_to("card", alert, card)) do
      [:skipped] -> :skipped
      _opened_or_open -> :delivered
    end
  end

  defp send_to("card", alert, message) do
    case open_card(alert, message) do
      {:ok, _card} ->
        :delivered

      {:error, error} ->
        Logger.warning("An alert could not open its decision card: #{Raised.kinds(error)}")
        :skipped
    end
  end

  defp send_to(target, alert, message) do
    state = %{
      alert: alert,
      target: target,
      message: message,
      delivered: false,
      targets: [],
      site_id: alert.site_id,
      actor: :system
    }

    case MishkaInstaller.Event.Hook.call(@event, state) do
      %{delivered: true} ->
        :delivered

      _nobody ->
        Logger.warning(
          ~s(The alert #{alert.id} was not sent to "#{target}": no installed plugin delivers it.)
        )

        :skipped
    end
  end

  # A failure one of whose open cards already asks every one of `people`.
  defp told_already?(%{failure: failure}, people, open),
    do: Enum.all?(people, &MapSet.member?(open, {failure, "user:" <> &1}))

  # The failures the alert's open cards are about, with whom each asks, one read.
  defp open_failures(alert) do
    MishkaAutomation.Wait
    |> Ash.Query.filter(
      purpose == :alert and state == :open and
        fragment("? ->> 'alert_id' = ?", decision, ^alert.id)
    )
    |> Ash.Query.select([:decision])
    |> Ash.read!(authorize?: false, tenant: alert.site_id)
    |> Enum.flat_map(fn %{decision: card} ->
      for person <- card["answered_by"] || [], do: {card["failure"], person}
    end)
    |> MapSet.new()
  end

  defp severity(%{level: "warn"}), do: :warn
  defp severity(_errors_only), do: :error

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
      "subject" => message[:subject] || message.body,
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
      "failure" => message[:failure],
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
