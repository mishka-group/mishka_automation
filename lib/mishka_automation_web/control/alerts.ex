# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.Alerts do
  @moduledoc """
  The Control room's alerts on the log (`MishkaAutomation.Alert`), drawn from what
  `MishkaAutomationWeb.Control.Page.alerts/2` read, with no query of their own:

    * `foot/1`: under the log, how many alerts watch it and a chip for each, red while its lines
      are over its line, grey while it is muted or snoozed; a chip opens the alert's drawer.
    * `head/2` and `drawer_body/1`: the drawer of one alert, its rule, what it matches right now
      and whether it is muted or snoozed, with Mute and Snooze.
    * `window/1`: "New alert", the alert's gervaz form (`:new_alert`) in a window.

  An alert only tells people, in their bell, with a decision card, or through a target a plugin
  adds (`MishkaAutomation.Alert.Deliver`); it never stops a run. The drawer names its ways, and a
  target no installed plugin delivers says it needs a plugin.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Alert, Scope}
  alias MishkaAutomation.Alert.{OnReceipts, Watch}
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaAutomationWeb.Helpers
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaGervaz.Toast

  @kept [
    :name,
    :source,
    :level,
    :contains,
    :operation,
    :receipt_status,
    :stage,
    :more_than,
    :within,
    :people,
    :deliver,
    :quiet,
    :quiet_from,
    :quiet_to,
    :quiet_days,
    :quiet_until
  ]
  @quiet [:muted, :snoozed_until]

  @window "control-alert-window"
  @drawer "control-alert-drawer"

  @doc """
  The ways an alert tells, in words: "In their bell, A decision card", a target no installed
  plugin delivers marked "Needs a plugin".
  """
  @spec ways(map()) :: String.t()
  def ways(alert) do
    targets = Map.get(alert, :deliver) || ["bell"]
    missing = MishkaAutomation.Alert.Deliver.needs_plugin(targets)

    Enum.map_join(targets, ", ", fn key ->
      label = MishkaAutomation.Alert.Deliver.label(key)

      case key in missing do
        true -> gettext("{$target} (Needs a plugin)", target: label)
        false -> label
      end
    end)
  end

  @doc "The id of the New alert window."
  @spec window_id() :: String.t()
  def window_id, do: @window

  @doc "The id of an alert's drawer."
  @spec drawer_id() :: String.t()
  def drawer_id, do: @drawer

  @doc """
  The alert `id` of what the page read (`data.alerts`), as `%{alert:, count:, hot?:}`, or nil
  when it is not among them (deleted, or another site's).
  """
  @spec entry(map() | nil, String.t() | nil) :: map() | nil
  def entry(%{alerts: alerts}, id) when is_binary(id), do: Enum.find(alerts, &(&1.alert.id == id))
  def entry(_data, _id), do: nil

  ## What the person presses

  @doc """
  Answers a press in an alert's drawer for `user`: `mute_alert` mutes or unmutes it,
  `snooze_alert` snoozes it for an hour or a day (`for`) or wakes it (`none`), `delete_alert` asks
  first and `do_delete_alert` deletes it with Undo on its toast. Answers `{:ok, socket}` once
  something changed (the page reads its alerts again) or `{:same, socket}`.
  """
  @spec press(String.t(), map(), Phoenix.LiveView.Socket.t()) ::
          {:ok | :same, Phoenix.LiveView.Socket.t()}
  def press(event, %{"id" => id} = params, socket) do
    user = socket.assigns.current_user

    case entry(socket.assigns.data, id) do
      nil -> {:same, Toast.push(socket, :error, gettext("This alert is gone."))}
      %{alert: alert} -> act(event, alert, params, socket, user)
    end
  end

  def press(_event, _params, socket), do: {:same, socket}

  defp act("mute_alert", alert, _params, socket, user) do
    muted? = not alert.muted

    words =
      if muted?,
        do: gettext("\"{$name}\" is muted: it tells nobody.", name: alert.name),
        else: gettext("\"{$name}\" tells its people again.", name: alert.name)

    set(socket, alert, %{muted: muted?}, user, words)
  end

  defp act("snooze_alert", alert, %{"for" => span}, socket, user) do
    case snooze_until(span) do
      {:ok, until} ->
        words =
          if until,
            do: gettext("\"{$name}\" is snoozed.", name: alert.name),
            else: gettext("\"{$name}\" is awake.", name: alert.name)

        set(socket, alert, %{snoozed_until: until}, user, words)

      :error ->
        {:same, socket}
    end
  end

  defp act("delete_alert", alert, _params, socket, _user) do
    confirm = [
      title: gettext("Delete the alert \"{$name}\"?", name: alert.name),
      body: gettext("Nobody is told about this pattern any more. The events stay in the log."),
      tone: :danger,
      confirm_label: gettext("Delete")
    ]

    {:same, Ask.ask(socket, confirm, alert, "do_delete_alert", %{"id" => alert.id})}
  end

  defp act("do_delete_alert", alert, _params, socket, user) do
    case Scope.destroy(alert, :destroy, user) do
      :ok ->
        new_socket =
          socket
          |> Windows.close(@drawer)
          |> Toast.push(:warn, gettext("The alert \"{$name}\" is deleted.", name: alert.name),
            undo: {:alert_back, Map.take(alert, @kept ++ @quiet), alert.site_id}
          )

        {:ok, new_socket}

      {:error, _refused} ->
        {:same, Toast.push(socket, :error, gettext("The alert could not be deleted."))}
    end
  end

  defp act(_event, _alert, _params, socket, _user), do: {:same, socket}

  defp snooze_until("hour"), do: {:ok, DateTime.add(DateTime.utc_now(), 1, :hour)}
  defp snooze_until("day"), do: {:ok, DateTime.add(DateTime.utc_now(), 24, :hour)}
  defp snooze_until("none"), do: {:ok, nil}
  defp snooze_until(_span), do: :error

  defp set(socket, alert, changes, user, words) do
    case Scope.update(alert, :set, changes, user) do
      {:ok, _alert} ->
        {:ok, Toast.push(socket, :ok, words)}

      {:error, _refused} ->
        {:same, Toast.push(socket, :error, gettext("The alert could not be changed."))}
    end
  end

  @doc """
  Makes again, for `user`, the alert a toast's Undo carries (`{:alert_back, attrs, site_id}`), as
  it was: muted or snoozed when it was deleted so (`attrs`' `muted` and `snoozed_until`). When it
  cannot be made again, such as when a way it told in lost its plugin since, the toast says why.
  """
  @spec restore(Phoenix.LiveView.Socket.t(), map(), String.t()) ::
          {:ok | :same, Phoenix.LiveView.Socket.t()}
  def restore(socket, attrs, site_id) do
    user = socket.assigns.current_user
    {quiet, made} = Map.split(attrs, @quiet)

    with {:ok, alert} <- Scope.create(Alert, :create, made, user, site_id),
         {:ok, alert} <- quiet_again(alert, quiet, user) do
      {:ok, Toast.push(socket, :ok, gettext("The alert \"{$name}\" is back.", name: alert.name))}
    else
      {:error, refused} ->
        words =
          gettext("The alert could not be made again: {$why}",
            why: MishkaGervaz.Errors.extract_error_message(refused, Alert)
          )

        {:same, Toast.push(socket, :error, words)}
    end
  end

  defp quiet_again(alert, %{muted: true} = quiet, user),
    do: Scope.update(alert, :set, quiet, user)

  defp quiet_again(alert, %{snoozed_until: %DateTime{}} = quiet, user),
    do: Scope.update(alert, :set, quiet, user)

  defp quiet_again(alert, _quiet, _user), do: {:ok, alert}

  @doc "Whether the alert is muted or snoozed at `now`: it tells nobody until it wakes."
  @spec quiet?(map(), DateTime.t()) :: boolean()
  def quiet?(alert, now \\ DateTime.utc_now()) do
    alert.muted or
      (not is_nil(alert.snoozed_until) and DateTime.compare(alert.snoozed_until, now) == :gt)
  end

  @doc """
  The alerts' row under the log: "2 alerts watch this log" (or "No alert watches this log") and
  a chip for each `%{alert:, count:, hot?:}` of `alerts` (with its site's name on All sites), and on a phone, where the page's head
  is left out, its own New alert.
  """
  attr(:alerts, :list, required: true)

  def foot(assigns) do
    ~H"""
    <div
      class="flex flex-wrap items-center gap-2 text-xs font-medium text-[#6f6d68]"
      data-testid="control-alerts"
    >
      <span data-testid="control-alerts-text">
        {case length(@alerts) do
          0 ->
            gettext("No alert watches this log")

          count ->
            gettext(
              ".input {$count :number}\n.match $count\none {{1 alert watches this log}}\n* {{{$count} alerts watch this log}}",
              count: count
            )
        end}
      </span>
      <button
        :for={entry <- @alerts}
        type="button"
        phx-click="alert"
        phx-value-id={entry.alert.id}
        class={[
          "inline-flex h-7 max-w-[240px] cursor-pointer items-center gap-1.5 rounded-lg border px-2.5 text-[11px] font-bold max-[640px]:h-10 max-[640px]:text-xs",
          chip_class(entry)
        ]}
        title={chip_title(entry)}
        data-testid="control-alert-chip"
        data-id={entry.alert.id}
        data-hot={to_string(entry.hot?)}
      >
        <Components.glyph name="bell" size={12} />
        <span class="truncate">{entry.alert.name}</span>
        <span :if={Helpers.site_name(entry.alert)} class="truncate font-medium" data-role="site">
          · {Helpers.site_name(entry.alert)}
        </span>
        <span class="font-medium opacity-75" data-role="count">
          {chip_count(entry)}
        </span>
      </button>
      <button
        type="button"
        phx-click="new_alert"
        class="hidden h-10 cursor-pointer items-center gap-1.5 rounded-lg border border-[#ecebe6] bg-white px-3 text-xs font-bold text-[#3a382f] max-[640px]:inline-flex"
        data-testid="control-alerts-new"
      >
        <Components.glyph name="bell" size={12} />
        {gettext("New alert")}
      </button>
    </div>
    """
  end

  defp chip_class(entry) do
    cond do
      quiet?(entry.alert) -> "border-[#ecebe6] bg-[#f2f1ec] text-[#6f6d68]"
      entry.hot? -> "border-[#f0d5dc] bg-[#fdf4f6] text-[#a23a52]"
      true -> "border-[#ecebe6] bg-[#faf9f6] text-[#3a382f]"
    end
  end

  defp chip_count(entry) do
    cond do
      entry.alert.muted -> gettext("muted")
      quiet?(entry.alert) -> gettext("snoozed")
      is_nil(entry.count) -> gettext("not shown to you")
      true -> gettext("{$count} now", count: entry.count)
    end
  end

  defp chip_title(%{count: nil}), do: unread_text()

  defp chip_title(entry) do
    gettext("{$count} matching events in the last {$minutes} min; it tells at more than {$line}",
      count: entry.count,
      minutes: entry.alert.within,
      line: entry.alert.more_than
    )
  end

  @doc """
  The drawer of one alert, `entry` (`%{alert:, count:, hot?:}`, nil while none is open), for
  `user`, its times in `zone`: its body, and in its foot Delete the alert and Show these events.
  """
  attr(:entry, :map, default: nil)
  attr(:user, :map, required: true)
  attr(:zone, :string, required: true)

  def drawer(assigns) do
    assigns = assign(assigns, head: head(assigns.entry, assigns.user), id: @drawer)

    ~H"""
    <Windows.drawer
      id={@id}
      title={@head.title}
      sub={@head.sub}
      icon={@head.icon}
      tone={@head.tone}
      chips={@head.chips}
      ui={UIAdapter}
    >
      <.drawer_body entry={@entry} zone={@zone} />
      <:actions>
        <Components.action_button
          :if={@entry}
          variant={:danger_outline}
          phx-click="delete_alert"
          phx-value-id={@entry.alert.id}
          data-testid="control-alert-delete"
        >
          {gettext("Delete the alert")}
        </Components.action_button>
        <Components.action_button
          :if={@entry}
          variant={:primary}
          phx-click="show_alert"
          phx-value-id={@entry.alert.id}
          data-testid="control-alert-show"
        >
          {gettext("Show these events")}
        </Components.action_button>
      </:actions>
    </Windows.drawer>
    """
  end

  @doc "The drawer's head of `entry` (`%{alert:, count:, hot?:}`) for `user`."
  @spec head(map() | nil, map()) :: map()
  def head(nil, _user), do: %{title: "", sub: nil, icon: "bell", tone: :info, chips: []}

  def head(%{alert: alert, hot?: hot?} = entry, user) do
    %{
      title: alert.name,
      sub: sub(alert),
      icon: "bell",
      tone: if(hot?, do: :danger, else: :info),
      chips: [state_chip(entry), maker_chip(alert, user)]
    }
  end

  defp sub(alert) do
    case Helpers.site_name(alert) do
      nil -> gettext("An alert on this log")
      name -> gettext("An alert on the log of {$site}", site: name)
    end
  end

  defp unread_text,
    do:
      gettext("It counts receipts, which you may not read. The permission \"{$name}\" lets you.",
        name: OnReceipts.permission()
      )

  defp state_chip(%{alert: alert, hot?: hot?, count: count}) do
    cond do
      alert.muted -> {:mute, gettext("Muted")}
      quiet?(alert) -> {:mute, gettext("Snoozed")}
      is_nil(count) -> {:mute, gettext("Not shown to you")}
      hot? -> {:danger, gettext("Over its line now")}
      true -> {:ok, gettext("Quiet")}
    end
  end

  defp maker_chip(%{user_id: id}, %{id: id}), do: {:mute, gettext("Made by you")}

  defp maker_chip(%{user: %{} = maker}, _user),
    do: {:mute, gettext("Made by {$name}", name: MishkaAutomation.People.display(maker))}

  defp maker_chip(_alert, _user), do: {:mute, gettext("Made by someone who left")}

  defp now_rows(%{count: nil}), do: [{gettext("Matching events"), unread_text()}]

  defp now_rows(%{count: count, alert: alert, hot?: hot?}),
    do: [
      {gettext("Matching events"),
       gettext("{$count} in the last {$minutes} min", count: count, minutes: alert.within)},
      {gettext("State"), (hot? && gettext("Over its line")) || gettext("Under its line")}
    ]

  @doc "The drawer's body of `entry`: its rule, what it matches right now, Mute and Snooze."
  attr(:entry, :map, default: nil)
  attr(:zone, :string, required: true)

  def drawer_body(%{entry: nil} = assigns), do: ~H""

  def drawer_body(assigns) do
    assigns = assign(assigns, :alert, assigns.entry.alert)

    ~H"""
    <div class="flex flex-col gap-[18px]" data-testid="control-alert-drawer-body">
      <Components.drawer_section title={gettext("Its rule")}>
        <Components.drawer_rows rows={
          rule(@alert) ++
            [
              {gettext("Tells at"),
               gettext("more than {$line} in {$minutes} min",
                 line: @alert.more_than,
                 minutes: @alert.within
               )},
              {gettext("Tells"),
               gettext(
                 ".input {$count :number}\n.match $count\none {{1 person}}\n* {{{$count} people}}",
                 count: length(@alert.people)
               )},
              {gettext("How"), ways(@alert)},
              {gettext("Quiet hours"), quiet_hours(@alert)}
            ]
        } />
      </Components.drawer_section>
      <Components.drawer_section title={gettext("Right now")}>
        <Components.drawer_rows rows={
          now_rows(@entry) ++ [{gettext("Last told"), told(@alert.told_at, @zone)}]
        } />
      </Components.drawer_section>
      <Components.drawer_section title={gettext("Tell them")}>
        <p class="m-0 text-[12.5px] font-medium text-[#5c5a54]" data-testid="control-alert-wakes">
          {wakes(@alert, @zone)}
        </p>
        <div class="mt-2.5 flex flex-wrap gap-2">
          <Components.action_button
            phx-click="mute_alert"
            phx-value-id={@alert.id}
            icon="bell"
            class="max-[640px]:h-10"
            data-testid="control-alert-mute"
          >
            {if @alert.muted, do: gettext("Unmute"), else: gettext("Mute")}
          </Components.action_button>
          <Components.action_button
            :if={not @alert.muted and not quiet?(@alert)}
            phx-click="snooze_alert"
            phx-value-id={@alert.id}
            phx-value-for="hour"
            icon="clock"
            class="max-[640px]:h-10"
            data-testid="control-alert-snooze-hour"
          >
            {gettext("Snooze for an hour")}
          </Components.action_button>
          <Components.action_button
            :if={not @alert.muted and not quiet?(@alert)}
            phx-click="snooze_alert"
            phx-value-id={@alert.id}
            phx-value-for="day"
            icon="clock"
            class="max-[640px]:h-10"
            data-testid="control-alert-snooze-day"
          >
            {gettext("Snooze for a day")}
          </Components.action_button>
          <Components.action_button
            :if={not @alert.muted and quiet?(@alert)}
            phx-click="snooze_alert"
            phx-value-id={@alert.id}
            phx-value-for="none"
            icon="bell"
            class="max-[640px]:h-10"
            data-testid="control-alert-wake"
          >
            {gettext("Wake it now")}
          </Components.action_button>
        </div>
      </Components.drawer_section>
      <Components.drawer_note>
        {gettext(
          "An alert only tells people. It never stops or pauses a run: budgets and levels do that."
        )}
      </Components.drawer_note>
    </div>
    """
  end

  defp rule(%{source: "receipt"} = alert),
    do: [
      {gettext("Watches"), Watch.source_label(alert.source)},
      {gettext("Operation"), alert.operation || gettext("Any operation")},
      {gettext("Status"), OnReceipts.status_label(alert.receipt_status)},
      {gettext("Stage that did not pass"), OnReceipts.stage_label(alert.stage)}
    ]

  defp rule(alert),
    do: [
      {gettext("Watches"), Watch.source_label(alert.source)},
      {gettext("Level"), Watch.level_label(alert.level)},
      {gettext("Contains"),
       (alert.contains in [nil, ""] && gettext("anything")) || alert.contains}
    ]

  defp quiet_hours(%{quiet: false} = alert), do: Watch.quiet_words(alert)

  defp quiet_hours(alert),
    do: gettext("{$window}; sent in one message after", window: Watch.quiet_words(alert))

  defp told(nil, _zone), do: gettext("Never")
  defp told(at, zone), do: clock(at, zone)

  defp wakes(%{muted: true}, _zone), do: gettext("Muted: it tells nobody until it is unmuted.")

  defp wakes(alert, zone) do
    case quiet?(alert) do
      true -> gettext("Snoozed until {$time}.", time: clock(alert.snoozed_until, zone))
      false -> gettext("It tells its people the next time the log goes over its line.")
    end
  end

  defp clock(at, zone) do
    local =
      case DateTime.shift_zone(at, zone) do
        {:ok, local} -> local
        {:error, _zone} -> at
      end

    Calendar.strftime(local, "%d %b, %H:%M")
  end

  @doc """
  "New alert": the alert's gervaz form in a window, started over each time it opens (`round`),
  telling `user` by default.
  """
  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)

  def window(assigns) do
    assigns = assign(assigns, form_id: "control-alert-form-#{assigns.round}", id: @window)

    ~H"""
    <UIAdapter.window
      id={@id}
      icon="bell"
      title={gettext("New alert")}
      sub={gettext("Tell someone when the log shows a pattern. An alert never stops a run.")}
      request_close={Windows.ask_close(@id)}
      class="sm:w-[min(720px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={MishkaAutomation.Alert}
        current_user={@user}
        defaults={%{people: [@user.id]}}
        submit={:external}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("It is checked every minute and kept with your name.")}
        </span>
        <Components.action_button phx-click={Windows.ask_close(@id)}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="control-alert-save"
        >
          {gettext("Create the alert")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
