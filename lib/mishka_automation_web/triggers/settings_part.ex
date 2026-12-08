# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.SettingsPart do
  @moduledoc """
  The Triggers part of the Settings page (#31): what may start a run on the site.

    * **Kinds**: a tile for each installed trigger type with how many workflows start that way
      (their builder trigger, `from_draft`), counted per kind in one read
      (`kind_counts/2`); a tile opens a drawer with what it is, an
      example, the checks before any start, the latest signals of that kind, and "Defaults" and
      "Open Workflows".
    * **Defaults**: the site's trigger defaults (`MishkaAutomation.Triggers.Defaults`) in a gervaz
      form (`MishkaAutomation.Triggers.DefaultsForm`).
    * **Signals, as they arrive**: the site's stored signals (`MishkaAutomation.Signal :log`),
      the newest 11 on top, live on `automation:signal:<site>:created`, with the count of today; All,
      Started something, Started nothing; Hold stops the log and counts what arrives, Follow again
      reads it once more. A line reads where it came from, its trigger and its workflow
      ("webhook · A signed webhook · Check invoices"), the read loading the two names. A line opens a drawer with where it came from, when, its id, the
      trigger, the result, the note, what arrived and "Open the workflow".

  On All sites the log asks for a site, since signals belong to one.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Plugins, Signal, Topics, Trigger}
  alias MishkaAutomation.Triggers.Defaults
  alias MishkaAutomation.Triggers.DefaultsForm
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaAutomationWeb.Triggers.Words
  alias MishkaCmsCore.Localized
  alias MishkaGervaz.Toast

  @shown %{"all" => :all, "started" => :started, "nothing" => :nothing}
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
       defaults?: false,
       round: 0,
       followed: nil
     )}
  end

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :part, :record, :context]))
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
  the kind's `MishkaAutomation.TriggerType` module. A key no type is registered for, and every
  kind with no site, is 0.
  """
  @spec kind_counts(String.t() | nil, [String.t()]) :: %{String.t() => non_neg_integer()}
  def kind_counts(nil, keys), do: Map.new(keys, &{&1, 0})
  def kind_counts(_site_id, []), do: %{}

  def kind_counts(site_id, keys) do
    main_key = MishkaAutomation.Workflow.Trigger.main_key()

    first =
      Ash.Query.filter(
        Trigger,
        from_draft == true and start_key == ^main_key and is_nil(removed_at)
      )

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
    assign(socket, defaults?: false)
  end

  defp heard(socket, {:form_cancelled, DefaultsForm}), do: assign(socket, defaults?: false)
  defp heard(socket, {:settings_changed, "automation.triggers." <> _}), do: socket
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
  def handle_event("shown", %{"value" => value}, socket) do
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

    {:noreply, assign(socket, kind: kind, kind_signals: kind_signals, line: nil)}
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

    {:noreply, assign(socket, line: line, kind: nil)}
  end

  def handle_event("close", _params, socket), do: {:noreply, assign(socket, kind: nil, line: nil)}

  def handle_event("defaults", _params, socket),
    do:
      {:noreply,
       assign(socket, defaults?: true, kind: nil, line: nil, round: socket.assigns.round + 1)}

  def handle_event("close_defaults", _params, socket),
    do: {:noreply, assign(socket, defaults?: false)}

  ## Drawing

  defp segments do
    [
      %{value: "all", label: gettext("All")},
      %{value: "started", label: gettext("Started something")},
      %{value: "nothing", label: gettext("Started nothing")}
    ]
  end

  defp total(kinds), do: Enum.reduce(kinds, 0, &(&1.count + &2))

  defp time(%DateTime{} = at), do: Calendar.strftime(at, "%H:%M:%S")

  defp line_text(signal) do
    [signal.source, title(signal.trigger) || what(signal.payload), name(signal.workflow)]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  defp title(%{title: title}) when is_binary(title), do: title
  defp title(_trigger), do: nil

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
      signal_days: to_string(values["signal_days"])
    }
  end

  @impl true
  def render(assigns) do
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
            {gettext(
              "The numbers are workflows of this site by their first trigger: %{count} in all.",
              count: total(@kinds || [])
            )}
          </div>
        </Frame.part>

        <section
          class="flex flex-col rounded-[18px] bg-[#17161a] px-5 py-[18px] text-white"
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
                {gettext("%{count} today", count: @today)}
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
              phx-value-value={segment.value}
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

      <Components.card
        :if={@defaults?}
        title={gettext("Defaults for triggers")}
        icon="shield"
        sub={
          gettext(
            "What a new trigger starts with on this site. A workflow can change these for itself."
          )
        }
        testid="settings-triggers-defaults-form"
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={"trigger-defaults-#{@round}"}
          resource={DefaultsForm}
          current_user={@context.actor}
          submit={:external}
          defaults={defaults_values(@context[:site_id])}
        />
        <div class="mt-4 flex justify-end gap-2 border-t border-[#f0efea] pt-4">
          <Components.action_button
            phx-click="close_defaults"
            phx-target={@myself}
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
        </div>
      </Components.card>

      <.aside :if={@kind} myself={@myself} title={@kind.label} testid="settings-trigger-kind-drawer">
        <p class="m-0 text-[13px] font-medium text-[#3a382f]">{Words.settings_text(@kind)}</p>
        <div class={[
          "mt-3 rounded-[10px] border border-[#ecebe6] bg-[#faf9f6] px-3 py-2 text-[11.5px] text-[#4f4bcc]",
          Components.mono_font()
        ]}>
          {@kind.example}
        </div>
        <h3 class="mt-4 mb-1 text-xs font-bold uppercase tracking-[0.08em] text-[#6f6d68]">
          {gettext("Before any start")}
        </h3>
        <ul class="m-0 pl-4 text-[12.5px] font-medium text-[#3a382f]">
          <li>{gettext("The person it runs as may run the workflow.")}</li>
          <li>{gettext("Its level allows it.")}</li>
          <li>{gettext("Its budget is not used up.")}</li>
          <li>{gettext("Over its parallel runs, the run waits its turn.")}</li>
        </ul>
        <h3 class="mt-4 mb-1 text-xs font-bold uppercase tracking-[0.08em] text-[#6f6d68]">
          {gettext("The latest signals")}
        </h3>
        <p :if={@kind_signals == []} class="m-0 text-xs font-medium text-[#6f6d68]">
          {gettext("No signal of this kind in the last minutes.")}
        </p>
        <div :for={signal <- @kind_signals} class="flex gap-2 text-[11.5px]">
          <span class={["text-[#6f6d68]", Components.mono_font()]}>{time(signal.inserted_at)}</span>
          <span class="flex-auto">{Words.outcome(signal.outcome)}</span>
        </div>
        <:actions>
          <Components.action_button phx-click="defaults" phx-target={@myself}>{gettext("Defaults")}</Components.action_button>
          <Components.action_button
            variant={:primary}
            navigate="/admin/dashboard/automation/workflows"
          >
            {gettext("Open Workflows")}
          </Components.action_button>
        </:actions>
      </.aside>

      <.aside
        :if={@line}
        myself={@myself}
        title={Words.outcome(@line.outcome)}
        testid="settings-signal-drawer"
      >
        <dl class="m-0 grid grid-cols-[auto_1fr] gap-x-4 gap-y-1.5 text-[12.5px]">
          <dt class="font-semibold text-[#6f6d68]">{gettext("From")}</dt>
          <dd class="m-0">{@line.source}</dd>
          <dt class="font-semibold text-[#6f6d68]">{gettext("When")}</dt>
          <dd class="m-0">{Localized.ago(@line.inserted_at)}</dd>
          <dt class="font-semibold text-[#6f6d68]">{gettext("Its id")}</dt>
          <dd class={["m-0 break-all", Components.mono_font()]}>{@line.event_id || "—"}</dd>
          <dt class="font-semibold text-[#6f6d68]">{gettext("Trigger")}</dt>
          <dd class="m-0">{(@line.trigger && @line.trigger.title) || "—"}</dd>
          <dt class="font-semibold text-[#6f6d68]">{gettext("Workflow")}</dt>
          <dd class="m-0">{(@line.workflow && @line.workflow.name) || "—"}</dd>
          <dt :if={@line.note} class="font-semibold text-[#6f6d68]">{gettext("Note")}</dt>
          <dd :if={@line.note} class="m-0">{@line.note}</dd>
        </dl>
        <h3 class="mt-4 mb-1 text-xs font-bold uppercase tracking-[0.08em] text-[#6f6d68]">
          {gettext("What arrived")}
        </h3>
        <pre class={[
          "m-0 max-h-60 overflow-auto rounded-[10px] bg-[#faf9f6] p-3 text-[11px]",
          Components.mono_font()
        ]}>{Jason.encode!(@line.payload, pretty: true)}</pre>
        <:actions>
          <Components.action_button
            :if={@line.workflow_id}
            variant={:primary}
            navigate={Routes.workflow_path(@line.workflow_id)}
            data-testid="settings-signal-open-workflow"
          >
            {gettext("Open the workflow")}
          </Components.action_button>
        </:actions>
      </.aside>
    </div>
    """
  end

  attr(:myself, :any, required: true)
  attr(:title, :string, required: true)
  attr(:testid, :string, required: true)
  slot(:inner_block, required: true)
  slot(:actions)

  defp aside(assigns) do
    ~H"""
    <div
      class="fixed inset-0 z-50 flex justify-end"
      phx-window-keydown="close"
      phx-key="Escape"
      phx-target={@myself}
      role="dialog"
      aria-modal="true"
      data-testid={@testid}
    >
      <div class="fixed inset-0 bg-[rgba(23,22,26,0.3)]" phx-click="close" phx-target={@myself}></div>
      <aside class="relative flex h-full w-full max-w-[440px] flex-col bg-white shadow-[0_0_40px_rgba(30,28,24,0.2)]">
        <div class="flex items-center gap-3 border-b border-[#f0efea] px-5 py-4">
          <h2 class={["m-0 flex-1 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {@title}
          </h2>
          <Components.action_button
            variant={:icon}
            icon="x"
            label={gettext("Close")}
            phx-click="close"
            phx-target={@myself}
          />
        </div>
        <div class="flex-1 overflow-y-auto px-5 py-4">{render_slot(@inner_block)}</div>
        <div :if={@actions != []} class="flex justify-end gap-2 border-t border-[#f0efea] px-5 py-3">
          {render_slot(@actions)}
        </div>
      </aside>
    </div>
    """
  end
end
