# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.SettingsPart do
  @moduledoc """
  The Triggers part of the Settings page (#31): what may start a run on the site.

    * **Kinds**: a tile for each installed trigger type (`MishkaAutomationWeb.Triggers.Words.kinds/0`)
      with how many workflows start that way
      (their builder trigger, `from_draft`), counted per kind in one read
      (`kind_counts/2`), read again when the page hears the site's workflows move
      (`{:settings_moved, kinds}`: a publish keeps their triggers in the same transaction); a
      tile opens a drawer with what it is, an
      example, the checks before any start, the latest signals of that kind, and "Defaults" and
      "Open Workflows".
    * **Defaults**: the site's trigger defaults (`MishkaAutomation.Triggers.Defaults`) in a gervaz
      form (`MishkaAutomation.Triggers.DefaultsForm`) in a window.
    * **Signals, as they arrive**: the site's stored signals (`MishkaAutomation.Signal :log`),
      the newest 11 on top, live on `automation:signal:<site>:created`, with the count of today; All,
      Started something, Started nothing; Hold stops the log and counts what arrives, Follow again
      reads it once more. A line reads where it came from, its trigger and its workflow
      ("webhook · A signed webhook · Check invoices"), the read loading the two names. A line opens a drawer with where it came from, when, its id, the
      trigger, the result, the note, what arrived and "Open the workflow".

  On All sites the log asks for a site, since signals belong to one. The drawers and the window
  are the Settings page's (`{:settings_window, :open | :close, id}`), so its Escape, backdrop and
  "Discard your changes?" apply.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Plugins, Signal, Topics, Trigger}
  alias MishkaAutomation.Triggers.Defaults
  alias MishkaAutomation.Triggers.DefaultsForm
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaAutomationWeb.Triggers.Words
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast

  @shown %{"all" => :all, "started" => :started, "nothing" => :nothing}
  @kind_drawer "settings-trigger-kind"
  @line_drawer "settings-signal"
  @defaults_window "settings-trigger-defaults"
  @line_load [workflow: [:name], trigger: [:title]]
  @lines 11

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       kinds: nil,
       signals: [],
       shown: :all,
       held?: false,
       held: 0,
       today: 0,
       kind: nil,
       kind_signals: [],
       line: nil,
       round: 0,
       followed: nil
     )}
  end

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> Frame.given(assigns)
      |> follow()
      |> first_read()

    {:ok, new_socket}
  end

  defp site(socket), do: socket.assigns.context[:site_id]

  defp first_read(%{assigns: %{kinds: nil}} = socket), do: socket |> kinds() |> signals()
  defp first_read(socket), do: socket

  defp follow(socket) do
    site_id = site(socket)

    case {site_id, socket.assigns.followed, connected?(socket)} do
      {nil, _followed, _connected} ->
        socket

      {^site_id, ^site_id, _connected} ->
        socket

      {site_id, _other, true} ->
        Enum.each(Topics.signals(site_id), &Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, &1))
        assign(socket, :followed, site_id)

      _not_yet ->
        socket
    end
  end

  defp kinds(socket) do
    site_id = site(socket)

    kinds = Words.kinds()
    counts = kind_counts(site_id, Enum.map(kinds, & &1.key))

    assign(socket, :kinds, Enum.map(kinds, &Map.put(&1, :count, counts[&1.key])))
  end

  @doc """
  How many workflows of `site_id` start by each kind in `keys`, by their main trigger (the
  builder's row of the main start, `from_draft` with `start_key` `"trigger"`, not removed), as `%{key => count}`: one read with one filtered
  count per kind, as `MishkaAutomation.Run.List.tiles/2` reads its tiles, each count named by
  the kind's `MishkaAutomation.TriggerType` module. A key no type is registered for is 0. With no
  site (a master on All sites, the only one the page gives none) every site's workflows are
  counted, through the engine's read of every site's triggers (`:engine_read`).
  """
  @spec kind_counts(String.t() | nil, [String.t()]) :: %{String.t() => non_neg_integer()}
  def kind_counts(_site_id, []), do: %{}

  def kind_counts(site_id, keys) do
    main_key = MishkaAutomation.Workflow.Trigger.main_key()

    first =
      Trigger
      |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, authorize?: false)
      |> Ash.Query.filter(from_draft == true and start_key == ^main_key and is_nil(removed_at))

    named =
      for key <- keys, {:ok, module} <- [Plugins.fetch(:trigger_types, key)], do: {key, module}

    aggregates =
      for {key, module} <- named,
          do: {module, :count, query: Ash.Query.filter(first, type == ^key)}

    counts = aggregated(first, aggregates, site_id)

    by_key = Map.new(named, fn {key, module} -> {key, Map.get(counts, module) || 0} end)
    Map.new(keys, &{&1, Map.get(by_key, &1, 0)})
  end

  defp aggregated(_query, [], _site_id), do: %{}

  defp aggregated(query, aggregates, site_id) do
    {:ok, counts} = Ash.aggregate(query, aggregates, tenant: site_id, authorize?: false)
    counts
  end

  defp signals(socket) do
    case site(socket) do
      nil ->
        assign(socket, signals: [], today: 0, held?: false, held: 0)

      site_id ->
        actor = socket.assigns.context.actor

        assign(socket,
          signals: log(site_id, actor, socket.assigns.shown, nil, @lines),
          today: today(site_id, actor),
          held?: false,
          held: 0
        )
    end
  end

  defp log(site_id, actor, shown, kind, limit) do
    Signal
    |> Ash.Query.for_read(:log, %{shown: shown, kind: kind})
    |> Ash.Query.load(@line_load)
    |> Ash.Query.limit(limit)
    |> Ash.read!(actor: actor, tenant: site_id, page: false)
  end

  defp today(site_id, actor) do
    since = DateTime.utc_now() |> DateTime.to_date() |> DateTime.new!(~T[00:00:00], "Etc/UTC")

    Signal
    |> Ash.Query.filter(inserted_at >= ^since)
    |> Ash.count!(actor: actor, tenant: site_id)
  end

  ## What it hears

  defp heard(socket, %Phoenix.Socket.Broadcast{
         topic: "automation:signal:" <> _,
         payload: %{data: %Signal{} = signal}
       }) do
    socket = assign(socket, :today, socket.assigns.today + 1)

    case {socket.assigns.held?, shown?(signal, socket.assigns.shown)} do
      {true, _shown} ->
        assign(socket, :held, socket.assigns.held + 1)

      {false, true} ->
        assign(
          socket,
          :signals,
          Enum.take([line(socket, signal) | socket.assigns.signals], @lines)
        )

      {false, false} ->
        socket
    end
  end

  defp heard(socket, {:form_saved, :create, %DefaultsForm{}}) do
    Toast.send_toast(:ok, gettext("The defaults for triggers are saved."))
    send(self(), {:settings_window, :close, @defaults_window})
    socket
  end

  defp heard(socket, {:form_cancelled, DefaultsForm}) do
    send(self(), {:settings_window, :close, @defaults_window})
    socket
  end

  defp heard(socket, {:settings_changed, "automation.triggers." <> _}), do: socket

  defp heard(socket, {:settings_moved, kinds}) do
    case MapSet.member?(kinds, :workflows) do
      true -> kinds(socket)
      false -> socket
    end
  end

  defp heard(socket, _message), do: socket

  defp line(socket, signal) do
    case Ash.load(signal, @line_load, actor: socket.assigns.context.actor, tenant: signal.site_id) do
      {:ok, loaded} -> loaded
      {:error, _gone} -> signal
    end
  end

  defp shown?(_signal, :all), do: true
  defp shown?(%{outcome: :started}, :started), do: true
  defp shown?(%{outcome: outcome}, :nothing), do: outcome != :started
  defp shown?(_signal, _shown), do: false

  ## Presses

  @impl true
  def handle_event("shown", %{"segment" => value}, socket) do
    new_socket =
      socket
      |> assign(:shown, Map.get(@shown, value, :all))
      |> signals()

    {:noreply, new_socket}
  end

  def handle_event("hold", _params, socket), do: {:noreply, assign(socket, held?: true, held: 0)}
  def handle_event("follow", _params, socket), do: {:noreply, signals(socket)}

  def handle_event("kind", %{"key" => key}, socket) do
    kind = Enum.find(socket.assigns.kinds, &(&1.key == key))

    kind_signals =
      case site(socket) do
        nil -> []
        site_id -> log(site_id, socket.assigns.context.actor, :all, key, 5)
      end

    send(self(), {:settings_window, :open, @kind_drawer, :drawer})
    {:noreply, assign(socket, kind: kind, kind_signals: kind_signals)}
  end

  def handle_event("line", %{"id" => id}, socket) do
    line =
      case Ash.get(Signal, id,
             actor: socket.assigns.context.actor,
             tenant: site(socket),
             load: [workflow: [:name], trigger: [:title]]
           ) do
        {:ok, signal} -> signal
        _gone -> nil
      end

    send(self(), {:settings_window, :open, @line_drawer, :drawer})
    {:noreply, assign(socket, :line, line)}
  end

  def handle_event("defaults", _params, socket) do
    send(self(), {:settings_window, :close, @kind_drawer})
    send(self(), {:settings_window, :open, @defaults_window})
    {:noreply, assign(socket, :round, socket.assigns.round + 1)}
  end

  ## Drawing

  defp segments do
    [
      %{value: "all", label: gettext("All")},
      %{value: "started", label: gettext("Started something")},
      %{value: "nothing", label: gettext("Started nothing")}
    ]
  end

  defp total(kinds), do: Enum.reduce(kinds, 0, &(&1.count + &2))

  defp counts_line(nil, count),
    do:
      gettext("The numbers are workflows of every site by their first trigger: {$count} in all.",
        count: count
      )

  defp counts_line(_site_id, count),
    do:
      gettext("The numbers are workflows of this site by their first trigger: {$count} in all.",
        count: count
      )

  defp time(%DateTime{} = at), do: Calendar.strftime(at, "%H:%M:%S")

  defp line_text(signal) do
    [signal.source, title(signal) || what(signal.payload), name(signal.workflow)]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  # What the trigger was called when the event arrived; one kept before that was stored takes the
  # trigger's name of today.
  defp title(%{trigger_title: title}) when title not in [nil, ""], do: title
  defp title(%{trigger: %{title: title}}) when title not in [nil, ""], do: title
  defp title(_signal), do: nil

  defp name(%{name: name}) when is_binary(name), do: name
  defp name(_workflow), do: nil

  defp what(%{"event" => event}) when is_binary(event), do: event
  defp what(%{"name" => name}) when is_binary(name), do: name
  defp what(%{"from" => from}) when is_binary(from), do: from
  defp what(_payload), do: nil

  defp defaults_values(site_id) do
    values = Defaults.all(site_id)

    %{
      site_id: site_id,
      timezone: values["timezone"],
      missed: values["missed"],
      signed: values["signed"],
      dedupe_hours: to_string(values["dedupe_hours"]),
      per_minute: to_string(values["per_minute"]),
      starts_wait_most: to_string(values["starts_wait_most"]),
      starts_wait_hours: to_string(values["starts_wait_hours"]),
      signal_days: to_string(values["signal_days"])
    }
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        kind_drawer: @kind_drawer,
        line_drawer: @line_drawer,
        defaults_window: @defaults_window
      )

    ~H"""
    <div id={@id} class="flex flex-col gap-4" data-testid="settings-triggers">
      <div class="grid grid-cols-1 gap-4 lg:grid-cols-2">
        <Frame.part
          title={gettext("Triggers")}
          sub={
            gettext(
              "What may start a run. Before any start: permission, level, budget and \"already running\" are checked."
            )
          }
          testid="settings-triggers-kinds"
        >
          <:tools>
            <Components.action_button
              phx-click="defaults"
              phx-target={@myself}
              icon="sliders"
              icon_size={13}
              data-testid="settings-triggers-defaults"
            >
              {gettext("Defaults")}
            </Components.action_button>
          </:tools>
          <div class="mt-[13px] grid grid-cols-1 gap-2.5 sm:grid-cols-2">
            <button
              :for={kind <- @kinds || []}
              type="button"
              phx-click="kind"
              phx-value-key={kind.key}
              phx-target={@myself}
              class="mk-card block cursor-pointer rounded-xl border border-[#ecebe6] bg-[#faf9f6] p-3 text-left text-[#1b1a18]"
              data-testid={"settings-trigger-kind-" <> kind.key}
            >
              <span class="flex items-center justify-between">
                <Frame.tile tone={Words.kind_tone(kind.key)} icon={kind.icon} size={32} />
                <span class={[
                  "text-lg font-semibold tracking-[-0.02em] text-[#17161a]",
                  Components.space_font()
                ]}>
                  {kind.count}
                </span>
              </span>
              <span class="mt-[9px] block text-[13px] font-bold text-[#17161a]">{kind.label}</span>
              <span class="mt-0.5 block text-[11.5px] font-medium text-[#6f6d68]">
                {Words.settings_text(kind)}
              </span>
              <span class={[
                "mt-[7px] block truncate text-[10px] text-[#4f4bcc]",
                Components.mono_font()
              ]}>
                {kind.example}
              </span>
            </button>
          </div>
          <div class="mt-3 text-[11.5px] font-medium text-[#6f6d68]">
            {counts_line(@context[:site_id], total(@kinds || []))}
          </div>
        </Frame.part>

        <section
          class={[
            Components.dark_block_class(),
            "flex flex-col rounded-[18px] px-5 py-[18px] text-white"
          ]}
          data-testid="settings-signals"
        >
          <div class="flex flex-wrap items-center justify-between gap-2">
            <span class="flex items-center gap-2 text-[13px] font-bold">
              <span class={[
                "h-2 w-2 rounded-full",
                (@held? && "bg-[#e9b949]") || "bg-[#5fd39a] mk-pulse-g"
              ]}></span>
              {gettext("Signals, as they arrive")}
            </span>
            <span class="flex items-center gap-2">
              <span
                class={["text-[10.5px] text-[#8a877f]", Components.mono_font()]}
                data-testid="settings-signals-today"
              >
                {gettext("{$count} today", count: @today)}
              </span>
              <button
                :if={!@held?}
                type="button"
                phx-click="hold"
                phx-target={@myself}
                class="cursor-pointer rounded-lg border border-[rgba(255,255,255,0.18)] bg-transparent px-2.5 py-[3px] text-[11px] font-bold text-white"
                data-testid="settings-signals-hold"
              >
                {gettext("Hold")}
              </button>
              <button
                :if={@held?}
                type="button"
                phx-click="follow"
                phx-target={@myself}
                aria-pressed="true"
                class="cursor-pointer rounded-lg border border-[rgba(255,255,255,0.18)] bg-transparent px-2.5 py-[3px] text-[11px] font-bold text-white"
                data-testid="settings-signals-follow"
              >
                {gettext("Follow again")}<span :if={@held > 0}> ({@held})</span>
              </button>
            </span>
          </div>
          <div class="mt-[5px] text-xs font-medium leading-normal text-[#b3b0a8]">
            {gettext(
              "Every incoming event is stored as one signal. A trigger filters on it. A repeated id starts nothing. Press a line to see it."
            )}
          </div>
          <div class="mt-2.5 flex flex-wrap gap-1.5" data-testid="settings-signals-shown">
            <button
              :for={segment <- segments()}
              type="button"
              phx-click="shown"
              phx-value-segment={segment.value}
              phx-target={@myself}
              aria-pressed={
                to_string(
                  @shown ==
                    Map.get(
                      %{"all" => :all, "started" => :started, "nothing" => :nothing},
                      segment.value
                    )
                )
              }
              data-testid={"settings-signals-shown-" <> segment.value}
              class={[
                "h-[26px] cursor-pointer rounded-lg border-0 px-[11px] text-[11.5px] font-bold",
                (Atom.to_string(@shown) == segment.value && "bg-white text-[#17161a]") ||
                  "bg-[rgba(255,255,255,0.08)] text-[#c9c7d1]"
              ]}
            >
              {segment.label}
            </button>
          </div>
          <div class={[
            "mt-2.5 flex flex-col gap-0.5 text-[11px] leading-normal",
            Components.mono_font()
          ]}>
            <button
              :for={signal <- @signals}
              type="button"
              phx-click="line"
              phx-value-id={signal.id}
              phx-target={@myself}
              class="flex w-full cursor-pointer gap-2.5 rounded-[7px] border-0 bg-transparent px-1.5 py-1 text-left leading-[normal] hover:bg-[rgba(255,255,255,0.06)]"
              data-testid="settings-signal-line"
            >
              <span class="flex-none text-[#8a877f]">{time(signal.inserted_at)}</span>
              <span class="min-w-0 flex-auto truncate text-[#c9c7d1]">{line_text(signal)}</span>
              <span
                class={["flex-none", Words.tone(signal.outcome)]}
                data-testid={"settings-signal-outcome-#{signal.outcome}"}
              >
                {Words.outcome(signal.outcome)}
              </span>
            </button>
          </div>
          <div
            :if={@signals == []}
            class="mt-2.5 rounded-[10px] border border-dashed border-[#3a3842] p-3.5 text-center text-xs font-semibold text-[#8a877f]"
            data-testid="settings-signals-empty"
          >
            {if is_nil(@context[:site_id]),
              do: gettext("Pick a site in the top bar to see its signals."),
              else: gettext("No signal of this kind in the last minutes.")}
          </div>
        </section>
      </div>

      <UIAdapter.window
        id={@defaults_window}
        icon="sliders"
        title={gettext("Defaults for triggers")}
        sub={
          gettext(
            "What a new trigger starts with on this site. A workflow can change them for itself."
          )
        }
        request_close={Windows.ask_close(@defaults_window)}
        class="sm:w-[min(680px,calc(100vw-48px))]"
      >
        <div data-testid="settings-triggers-defaults-form">
          <.live_component
            :if={@round > 0}
            module={MishkaGervaz.Form.Web.Live}
            id={"trigger-defaults-#{@round}"}
            resource={DefaultsForm}
            current_user={@context.actor}
            submit={:external}
            notify_dirty
            defaults={defaults_values(@context[:site_id])}
          />
        </div>
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button
            phx-click={Windows.ask_close(@defaults_window)}
            data-testid="settings-triggers-defaults-cancel"
          >
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={"trigger-defaults-#{@round}-form"}
            data-testid="settings-triggers-defaults-save"
          >
            {gettext("Save the defaults")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>

      <Windows.drawer
        id={@kind_drawer}
        title={(@kind && @kind.label) || gettext("A kind of trigger")}
        sub={@kind && kind_sub(@kind)}
        icon={(@kind && @kind.icon) || "bolt"}
        tone={:info}
        chips={(@kind && [{:info, workflows(@kind.count)}]) || []}
        ui={UIAdapter}
      >
        <div
          :if={@kind}
          class="flex flex-col gap-[18px]"
          data-testid="settings-trigger-kind-drawer"
        >
          <Components.drawer_section title={gettext("What it is")}>
            <p class="m-0 text-[12.5px] leading-[1.6] font-medium text-[#3a382f]">
              {Words.settings_text(@kind)}
            </p>
          </Components.drawer_section>
          <Components.drawer_section :if={@kind[:example]} title={gettext("An example")}>
            <Components.drawer_code
              id={"settings-trigger-kind-copy-#{@kind.key}"}
              code={@kind.example}
            />
          </Components.drawer_section>
          <Components.drawer_section title={gettext("Checked before every start")}>
            <Components.drawer_list items={checks()} />
          </Components.drawer_section>
          <Components.drawer_section title={gettext("The latest ones")}>
            <Components.drawer_list items={latest(@kind_signals)} />
          </Components.drawer_section>
        </div>
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button
            phx-click="defaults"
            phx-target={@myself}
            data-testid="settings-trigger-kind-defaults"
          >
            {gettext("Defaults")}
          </Components.action_button>
          <Components.action_button variant={:primary} navigate={Routes.workflows_path()}>
            {gettext("Open Workflows")}
          </Components.action_button>
        </:footer>
      </Windows.drawer>

      <Windows.drawer
        id={@line_drawer}
        title={(@line && line_text(@line)) || gettext("A signal")}
        sub={@line && gettext("A signal · {$at}", at: time(@line.inserted_at))}
        icon={line_icon(@line, @kinds)}
        tone={line_tone(@line)}
        chips={line_chips(@line, @kinds)}
        ui={UIAdapter}
      >
        <div :if={@line} class="flex flex-col gap-[18px]" data-testid="settings-signal-drawer">
          <Components.drawer_section title={gettext("The signal")}>
            <Components.drawer_rows
              mono={[gettext("Its id")]}
              rows={[
                {gettext("Came from"), @line.source},
                {gettext("Arrived"), time(@line.inserted_at)},
                {gettext("Its id"), @line.event_id || "—"},
                {gettext("Trigger that looked at it"), title(@line) || "—"},
                {gettext("Result"), Words.outcome(@line.outcome)}
              ]}
            />
          </Components.drawer_section>
          <Components.drawer_note tone={line_tone(@line)}>
            {@line.note || line_note(@line.outcome)}
          </Components.drawer_note>
          <Components.drawer_section title={gettext("What arrived")}>
            <Components.drawer_code
              id="settings-signal-copy"
              code={Jason.encode!(@line.payload, pretty: true)}
            />
          </Components.drawer_section>
        </div>
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button phx-click={Windows.ask_close(@line_drawer)}>
            {gettext("Close")}
          </Components.action_button>
          <Components.action_button
            :if={@line && @line.workflow_id}
            variant={:primary}
            navigate={Routes.workflow_path(@line.workflow_id)}
            data-testid="settings-signal-open-workflow"
          >
            {gettext("Open \"{$name}\"", name: name(@line.workflow) || gettext("the workflow"))}
          </Components.action_button>
        </:footer>
      </Windows.drawer>
    </div>
    """
  end

  defp kind_sub(kind),
    do:
      gettext("A kind of trigger · {$workflows} start this way", workflows: workflows(kind.count))

  defp workflows(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 workflow}}\n* {{{$count} workflows}}",
        count: count || 0
      )

  defp checks do
    [
      %{
        title: gettext("Permission"),
        note: gettext("May this person, bot or service start this workflow on this site?"),
        tone: :ok
      },
      %{
        title: gettext("Level"),
        note: gettext("What may the workflow do alone, and what must ask?"),
        tone: :ok
      },
      %{
        title: gettext("Budget"),
        note: gettext("Is money left for the workflow, its project and the site?"),
        tone: :ok
      },
      %{
        title: gettext("Already running"),
        note: gettext("Is the same event already being handled?"),
        tone: :ok
      }
    ]
  end

  defp latest([]), do: [%{title: gettext("None in the last minutes"), tone: :mute}]

  defp latest(signals) do
    for signal <- signals do
      %{
        title: line_text(signal),
        note: time(signal.inserted_at) <> " · " <> Words.outcome(signal.outcome),
        tone: line_tone(signal)
      }
    end
  end

  defp line_tone(%{outcome: outcome}) when outcome in [:started, :queued, :woke], do: :ok
  defp line_tone(%{outcome: outcome}) when outcome in [:refused, :failed], do: :danger
  defp line_tone(%{outcome: :skipped}), do: :warn
  defp line_tone(_line), do: :mute

  defp line_kind(%{kind: key}, kinds) when is_list(kinds), do: Enum.find(kinds, &(&1.key == key))
  defp line_kind(_line, _kinds), do: nil

  defp line_icon(line, kinds) do
    case line_kind(line, kinds) do
      %{icon: icon} when is_binary(icon) -> icon
      _none -> "pulse"
    end
  end

  defp line_chips(nil, _kinds), do: []

  defp line_chips(line, kinds) do
    kind = line_kind(line, kinds)

    [{line_tone(line), Words.outcome(line.outcome)}] ++
      if(kind, do: [{:mute, kind.label}], else: [])
  end

  defp line_note(outcome) when outcome in [:started, :queued],
    do:
      gettext(
        "It passed the four checks before a start: permission, level, budget and \"already running\"."
      )

  defp line_note(:woke),
    do: gettext("It is in the mailbox of the bot, whose limits say when it wakes.")

  defp line_note(outcome) when outcome in [:refused, :failed],
    do:
      gettext(
        "It was refused before anything read it. A wrong signature never reaches a workflow."
      )

  defp line_note(_outcome),
    do: gettext("It started nothing. The signal is kept, so you can see why.")
end
