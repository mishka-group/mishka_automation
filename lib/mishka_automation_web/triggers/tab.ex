# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.Tab do
  @moduledoc """
  One workflow's Triggers tab (#56): a card for each of its triggers (`MishkaAutomation.Trigger`),
  the builder's first, with its kind, title, detail, last and next time, how often today a chain
  of workflows deeper than the site allows was stopped on it (`Words.deep_stops/2`), why the last
  thing it heard started nothing (`MishkaAutomation.Triggers.Unstarted`), its on/off switch (at
  once, no publish), its code box with Copy, "Send a test" (a sandbox run as the person, for a
  runner of the project), Edit and the trash (with Undo); "Add a trigger" opens the trigger form
  (`MishkaAutomation.Triggers.TriggerForm`) in a window the page keeps
  (`MishkaCmsCoreWeb.Live.Admin.Windows`, opened and closed with
  `{:workflow_window, :open | :close, id}`): its close button, backdrop, Escape and Cancel ask
  "Discard your changes?" first when the form holds changes. A workflow with no trigger by hand shows the always-on
  "By hand" card. A By hand trigger has no on/off switch: Run now works whatever it holds, so its
  card says "always on" instead, or that it starts nothing while the workflow is archived.

  The builder's trigger cards are designed in the builder, one per start; each row here follows
  its start (`start_key`) each time the workflow goes live. Its card says so, names its start
  (its start group's name in the draft), opens the builder instead of the form, cannot be
  removed, and says when the builder holds a change to that start that is not live yet. A draft never published shows
  the builder's card as it will be, dashed.

  A webhook's secret is shown once, right after the trigger is added, with the whole address.
  Its card then shows the address with the secret's first eight characters, which is the working
  address of a signed webhook, so Copy copies it whole. A webhook whose address holds the whole
  secret shows its address sealed and offers no Copy: "Make a new secret" (a publisher, after
  "Make a new secret?") replaces the secret through `:new_secret`, so the old address and
  signature stop, and shows the new address and secret once, the same way.

  A trigger that lets words from outside in has Limits, how much they may start in a day, and where it is told who wrote them,
  Known writers (`MishkaAutomationWeb.Triggers.LimitsWindow`, for who may publish).

  Above the cards it says how many starts wait and for how long, how many events wait to be
  gathered (`MishkaAutomation.Triggers.Gather`), what was turned away, and which
  starts waited too long (`Words.waiting/1`, `MishkaAutomation.Triggers.Waiting`).

  It follows `automation:trigger:<workflow_id>` and the site's signals; the page hands it what it hears (`heard:`), and
  `changed:`/`retry:` read it again. Adding, changing, switching and removing need the publisher
  role in the workflow's project; a viewer sees the cards only. While the workflow is archived each
  of those buttons rests and says why (`MishkaAutomationWeb.Templates.WorkflowParts.rests/1`), and the
  actions refuse it (`MishkaAutomation.Resources.Validations.WorkflowNotArchived`).
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Guard.{Said, Trusted}
  alias MishkaAutomation.{GuardWriter, Scope, Topics, Trigger}
  alias MishkaAutomation.Memory.Stats
  alias MishkaAutomation.Resources.Changes.SyncTriggers
  alias MishkaAutomation.Resources.Fragments.WorkflowStarts
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Triggers.{DayLimitsForm, TriggerForm, Unstarted}
  alias MishkaAutomation.TriggerType.Webhook
  alias MishkaAutomation.Workflow.{Draft, Readable, States}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Triggers.{LimitsWindow, Words}
  alias MishkaAutomationWeb.UIAdapter
  alias MishkaCmsCoreWeb.Live.Admin.{LivePage, Windows}
  alias MishkaGervaz.Toast

  @window "trigger-window"

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       triggers: nil,
       in_memory_at: nil,
       unstarted: %{},
       starts: nil,
       today: nil,
       editing: nil,
       removing: nil,
       renewing: nil,
       trusting: nil,
       limiting: nil,
       knowing: nil,
       secret: nil,
       round: 0,
       followed: nil,
       error?: false
     )}
  end

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}
  def update(%{changed: true}, socket), do: {:ok, read(socket)}
  def update(%{retry: _key}, socket), do: {:ok, read(socket)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :part, :record, :context]))
      |> follow()
      |> first_read()

    {:ok, new_socket}
  end

  defp first_read(%{assigns: %{triggers: nil}} = socket), do: read(socket)
  defp first_read(socket), do: socket

  defp follow(%{assigns: %{record: %{id: id}, followed: id}} = socket), do: socket

  defp follow(%{assigns: %{record: %{id: id, site_id: site_id}}} = socket) do
    case connected?(socket) do
      true ->
        topics = Topics.triggers(id) ++ Topics.signals(site_id)
        Enum.each(topics, &Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, &1))
        assign(socket, :followed, id)

      false ->
        socket
    end
  end

  defp read(socket) do
    %{record: workflow, context: context} = socket.assigns

    case MishkaAutomation.list_triggers(workflow.id,
           actor: context.actor,
           tenant: workflow.site_id,
           load: [:last_run_at, :unmatched_today]
         ) do
      {:ok, triggers} ->
        assign(socket,
          triggers: triggers,
          unstarted: Unstarted.by_trigger(triggers, workflow.site_id),
          starts: starts(workflow, context.actor),
          in_memory_at: in_memory_at(workflow, context.actor),
          today: SiteClock.today(workflow.site_id),
          host: Words.host(workflow.site_id),
          may?: may?(workflow, context.actor),
          may_trust?: may_trust?(triggers, context.actor, workflow.site_id),
          trusted_by: trusted_by(triggers, context.actor),
          error?: false
        )

      {:error, _refused} ->
        assign(socket,
          triggers: [],
          unstarted: %{},
          today: SiteClock.today(workflow.site_id),
          host: nil,
          may?: false,
          may_trust?: false,
          trusted_by: %{},
          error?: true
        )
    end
  end

  # A run in memory leaves no run of its own: its minute is read for a workflow that runs there alone.
  defp in_memory_at(%{live_mode: :memory} = workflow, actor), do: Stats.last_at(workflow, actor)
  defp in_memory_at(_durable, _actor), do: nil

  # What waits and what was turned away, in one read; nil when the reader may not see it.
  defp starts(workflow, actor) do
    MishkaAutomation.Workflow
    |> Ash.Query.filter(id == ^workflow.id)
    |> Ash.Query.select([:id, :site_id, :starts_wait_most, :starts_wait_hours])
    |> Ash.Query.load([:unlogged_today | WorkflowStarts.shown()])
    |> Ash.read_one(actor: actor, tenant: workflow.site_id)
    |> case do
      {:ok, starts} -> starts
      {:error, _refused} -> nil
    end
  end

  # A trigger acts on the live workflow, so who may pause it may change its triggers.
  defp may?(workflow, actor) do
    Ash.can?({workflow, Scope.action(actor, :pause)}, actor,
      tenant: workflow.site_id,
      maybe_is: false
    )
  end

  defp may_trust?(triggers, actor, site_id) do
    case Enum.find(triggers, &(&1.type == "webhook")) do
      nil ->
        false

      webhook ->
        Ash.can?({webhook, Scope.action(actor, :trust)}, actor, tenant: site_id, maybe_is: false)
    end
  end

  defp trusted_by(triggers, actor) do
    case for(%{trusted_by_id: id} when id != nil <- triggers, do: id) do
      [] -> %{}
      ids -> MishkaAutomation.People.by_id(ids, actor)
    end
  end

  ## What it hears

  defp heard(socket, {:form_saved, :create, %TriggerForm{} = saved}) do
    Toast.send_toast(
      :ok,
      gettext("The trigger \"{$kind}\" is saved.", kind: Words.module(saved.kind).info().label)
    )

    socket
    |> closed()
    |> assign(:secret, secret(saved, socket.assigns[:host]))
    |> read()
  end

  defp heard(socket, {:form_cancelled, TriggerForm}), do: closed(socket)

  defp heard(socket, {:form_saved, :create, %DayLimitsForm{title: title}}) do
    Toast.send_toast(:ok, gettext("The limits of \"{$title}\" are saved.", title: title))
    send(self(), {:workflow_window, :close, LimitsWindow.limits_id()})
    socket |> assign(:limiting, nil) |> read()
  end

  defp heard(socket, {:form_cancelled, DayLimitsForm}) do
    send(self(), {:workflow_window, :close, LimitsWindow.limits_id()})
    assign(socket, :limiting, nil)
  end

  # The list shows them itself; the form is ready for the next one.
  defp heard(socket, {:form_saved, :create, %GuardWriter{name: name}}) do
    Toast.send_toast(:ok, gettext("{$name} is known now.", name: name))
    update(socket, :round, &(&1 + 1))
  end

  defp heard(socket, {:toast_undo, %{trigger_back: id}}) do
    with %Trigger{} = trigger <- removed(socket, id),
         {:ok, back} <-
           Scope.update(trigger, :bring_back, socket.assigns.context.actor) do
      Toast.send_toast(:ok, gettext("The trigger \"{$title}\" is back.", title: back.title))
    else
      refused -> refused(refused, gettext("You may not bring this trigger back."))
    end

    read(socket)
  end

  defp heard(socket, %Phoenix.Socket.Broadcast{topic: "automation:trigger:" <> _id}),
    do: read(socket)

  defp heard(socket, _message), do: socket

  defp opened(socket, editing) do
    send(self(), {:workflow_window, :open, @window})
    assign(socket, editing: editing, round: socket.assigns.round + 1)
  end

  defp closed(socket) do
    send(self(), {:workflow_window, :close, @window})
    assign(socket, :editing, nil)
  end

  defp secret(%{added?: true, secret: secret, kind: "webhook", trigger_id: id}, host)
       when is_binary(secret) do
    Trigger
    |> Ash.get!(id, authorize?: false, tenant: nil, action: :engine_read)
    |> shown_secret(secret, host)
  end

  defp secret(_saved, _host), do: nil

  defp shown_secret(trigger, secret, host) do
    token = if Webhook.sealed?(trigger.settings), do: secret, else: trigger.secret_hint
    address = Webhook.address(host, trigger.id, token)

    %{secret: secret, address: address, verify: trigger.settings["verify"]}
  end

  defp removed(socket, id) do
    %{record: workflow, context: context} = socket.assigns

    case Ash.get(Trigger, id, actor: context.actor, tenant: workflow.site_id) do
      {:ok, trigger} -> trigger
      _gone -> nil
    end
  end

  ## Presses

  @impl true
  def handle_event("add", _params, socket), do: {:noreply, opened(socket, :new)}

  def handle_event("edit", %{"id" => id}, socket) do
    case find(socket, id) do
      %Trigger{from_draft: false} = trigger -> {:noreply, opened(socket, trigger)}
      _builder_or_gone -> {:noreply, socket}
    end
  end

  def handle_event("limits", %{"id" => id}, socket),
    do: {:noreply, open(socket, :limiting, id, LimitsWindow.limits_id())}

  def handle_event("writers", %{"id" => id}, socket),
    do: {:noreply, open(socket, :knowing, id, LimitsWindow.writers_id())}

  def handle_event("guard_writer_off", %{"id" => id}, socket) when is_binary(id) do
    %{record: workflow, context: context} = socket.assigns

    with {:ok, writer} <- Ash.get(GuardWriter, id, actor: context.actor, tenant: workflow.site_id),
         :ok <- Scope.destroy(writer, :remove, context.actor) do
      Toast.send_toast(:ok, gettext("{$name} is not known any more.", name: writer.name))
    else
      refused -> refused(refused, gettext("You may not change who is known here."))
    end

    {:noreply, socket}
  end

  def handle_event("hide_secret", _params, socket), do: {:noreply, assign(socket, :secret, nil)}

  def handle_event("switch", %{"id" => id}, socket) do
    with %Trigger{} = trigger <- find(socket, id),
         {:ok, switched} <-
           Scope.update(trigger, :switch, %{on: !trigger.on}, socket.assigns.context.actor) do
      switched_toast(switched)
    else
      refused -> refused(refused, gettext("You may not switch this trigger."))
    end

    {:noreply, read(socket)}
  end

  def handle_event("copied", _params, socket) do
    Toast.send_toast(:info, gettext("Copied."))
    {:noreply, socket}
  end

  def handle_event("test", %{"id" => id}, socket) do
    workflow = socket.assigns.record

    case find(socket, id) do
      %Trigger{} = trigger ->
        trigger
        |> Scope.update(:send_test, %{}, socket.assigns.context.actor)
        |> tested(workflow)

      nil ->
        :ok
    end

    {:noreply, read(socket)}
  end

  def handle_event("ask_remove", %{"id" => id}, socket),
    do: {:noreply, assign(socket, :removing, find(socket, id))}

  def handle_event("cancel_remove", _params, socket),
    do: {:noreply, assign(socket, :removing, nil)}

  def handle_event("remove", _params, %{assigns: %{removing: %Trigger{} = trigger}} = socket) do
    case Scope.update(trigger, :remove, socket.assigns.context.actor) do
      {:ok, removed} ->
        Toast.send_toast(
          :info,
          gettext("The trigger \"{$title}\" was removed.", title: removed.title),
          undo: %{trigger_back: removed.id}
        )

      refused ->
        refused(refused, gettext("You may not remove this trigger."))
    end

    {:noreply, socket |> assign(:removing, nil) |> read()}
  end

  def handle_event("remove", _params, socket), do: {:noreply, socket}

  def handle_event("ask_trust", %{"id" => id}, socket),
    do: {:noreply, assign(socket, :trusting, find(socket, id))}

  def handle_event("cancel_trust", _params, socket),
    do: {:noreply, assign(socket, :trusting, nil)}

  def handle_event("trust", _params, %{assigns: %{trusting: %Trigger{} = trigger}} = socket),
    do: {:noreply, trusted(socket, trigger, :trust)}

  def handle_event("trust", _params, socket), do: {:noreply, socket}

  def handle_event("untrust", %{"id" => id}, socket) do
    case find(socket, id) do
      %Trigger{} = trigger -> {:noreply, trusted(socket, trigger, :untrust)}
      nil -> {:noreply, socket}
    end
  end

  def handle_event("ask_new_secret", %{"id" => id}, socket),
    do: {:noreply, assign(socket, :renewing, find(socket, id))}

  def handle_event("cancel_new_secret", _params, socket),
    do: {:noreply, assign(socket, :renewing, nil)}

  def handle_event("new_secret", _params, %{assigns: %{renewing: %Trigger{} = trigger}} = socket) do
    shown =
      case Scope.update(trigger, :new_secret, socket.assigns.context.actor) do
        {:ok, %Trigger{__metadata__: %{secret: secret}} = renewed} ->
          Toast.send_toast(
            :warn,
            gettext("\"{$title}\" has a new secret. The old address and signature stopped.",
              title: renewed.title
            )
          )

          shown_secret(renewed, secret, socket.assigns[:host])

        refused ->
          refused(refused, gettext("You may not make a new secret for this trigger."))
          socket.assigns.secret
      end

    new_socket = socket |> assign(renewing: nil, secret: shown) |> read()
    {:noreply, new_socket}
  end

  def handle_event("new_secret", _params, socket), do: {:noreply, socket}

  defp open(socket, key, id, window) do
    case find(socket, id) do
      %Trigger{} = trigger ->
        send(self(), {:workflow_window, :open, window})
        assign(socket, [{key, trigger}, round: socket.assigns.round + 1])

      nil ->
        socket
    end
  end

  defp trusted(socket, trigger, turn) do
    case {Scope.update(trigger, turn, socket.assigns.context.actor), turn} do
      {{:ok, turned}, :trust} ->
        Toast.send_toast(:ok, gettext("\"{$title}\" is a trusted source.", title: turned.title))

      {{:ok, turned}, :untrust} ->
        Toast.send_toast(
          :ok,
          gettext(
            "\"{$title}\" is not trusted any more. Runs that had begun keep what they were given.",
            title: turned.title
          )
        )

      {refused, _turn} ->
        refused(refused, gettext("You may not say which sources this site trusts."))
    end

    socket |> assign(:trusting, nil) |> read()
  end

  # What a value of the trigger or the state of its workflow refuses is said in its own words.
  defp refused({:error, %Ash.Error.Invalid{} = error}, _may_not),
    do: Toast.send_toast(:error, States.message(error))

  defp refused(_forbidden_or_gone, may_not), do: Toast.send_toast(:error, may_not)

  defp find(socket, id), do: Enum.find(socket.assigns.triggers || [], &(&1.id == id))

  defp switched_toast(%{on: true} = trigger),
    do: Toast.send_toast(:ok, gettext("The trigger \"{$title}\" is on.", title: trigger.title))

  defp switched_toast(trigger),
    do:
      Toast.send_toast(
        :warn,
        gettext("The trigger \"{$title}\" is off. It starts nothing now.", title: trigger.title)
      )

  defp tested({:ok, %Trigger{__metadata__: %{signal: signal}}}, workflow),
    do: told(signal, workflow)

  defp tested({:error, %Ash.Error.Forbidden{}}, _workflow),
    do: Toast.send_toast(:error, gettext("You may not send a test of this trigger."))

  defp tested(_failed, _workflow),
    do: Toast.send_toast(:error, gettext("The test could not start."))

  defp told(%{outcome: :started, run_id: run_id}, workflow) do
    Toast.send_toast(
      :ok,
      gettext("A test was sent. A sandbox run of \"{$name}\" started.", name: workflow.name),
      navigate: Routes.run_path(run_id),
      link_label: gettext("Follow it")
    )
  end

  defp told(%{note: note}, _workflow) when is_binary(note), do: Toast.send_toast(:error, note)

  defp told(_signal, _workflow),
    do: Toast.send_toast(:error, gettext("The test could not start."))

  ## Drawing

  defp builder_row(triggers), do: Enum.find(triggers, & &1.from_draft)
  defp by_hand?(triggers), do: Enum.any?(triggers, &(&1.type == "manual"))

  defp draft_card(workflow) do
    card = SyncTriggers.card(Readable.of(workflow))
    module = Words.module(card["type"])
    info = module.info()

    %{
      title: module.title(card["settings"] || %{}),
      label: info.label,
      icon: info.icon
    }
  end

  # Each start's name, by its key, as the draft names its start group.
  defp start_names(draft),
    do: Map.new(Draft.start_names(draft["triggers"] || [], draft["groups"] || []))

  defp card_changed?(draft, row) do
    card =
      Enum.find_value(SyncTriggers.starts(draft), %{"type" => row.type}, fn {key, trigger} ->
        key == row.start_key && trigger
      end)

    card["type"] != row.type or
      Map.reject(card["settings"] || %{}, fn {_key, value} -> is_nil(value) end) !=
        Map.take(row.settings, Map.keys(card["settings"] || %{}))
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        waiting: Words.waiting(assigns.starts || %{}),
        unlogged: Words.unlogged(assigns.starts || %{}),
        builder: builder_row(assigns.triggers || []),
        rests: WorkflowParts.rests(assigns.record),
        starts: start_names(Readable.of(assigns.record))
      )

    ~H"""
    <div id={@id} class="flex flex-col gap-3" data-testid="triggers-tab">
      <div class="flex flex-wrap items-center justify-between gap-2.5">
        <div class="text-xs font-medium text-[#6f6d68]">
          {gettext("A workflow can have several triggers. Each run says which one started it.")}
        </div>
        <Components.action_button
          :if={@may?}
          icon="plus"
          why={@rests}
          phx-click="add"
          phx-target={@myself}
          data-testid="triggers-add"
        >
          {gettext("Add a trigger")}
        </Components.action_button>
      </div>

      <Components.banner :if={@error?} tone={:bad} icon="info" testid="triggers-error">
        {gettext("The triggers could not be read.")}
      </Components.banner>

      <div
        :if={@waiting != [] or @unlogged}
        class="flex flex-col gap-1"
        data-testid="triggers-waiting"
      >
        <p
          :for={sentence <- @waiting}
          class="m-0 text-xs font-semibold text-[#8a6414]"
          data-testid="triggers-waiting-line"
        >
          {sentence}
        </p>
        <p
          :if={@unlogged}
          class="m-0 text-xs font-medium text-[#6f6d68]"
          data-testid="triggers-unlogged"
        >
          {@unlogged}
        </p>
      </div>

      <section
        :if={@secret}
        class="rounded-2xl border border-[#e3cf9a] bg-[#fbf3df] p-4"
        data-testid="triggers-secret"
      >
        <div class="text-[13px] font-bold text-[#8a6414]">
          {gettext("Keep this secret now. It is sealed and never shown in full again.")}
        </div>
        <div
          class={[
            "mt-2 break-all rounded-[10px] border border-[#ecebe6] bg-white px-3 py-2 text-[11.5px] text-[#4f4bcc]",
            Components.mono_font()
          ]}
          data-testid="triggers-secret-address"
        >
          {@secret.address}
        </div>
        <div
          :if={@secret.verify == "hmac_sha256"}
          class={[
            "mt-2 break-all rounded-[10px] border border-[#ecebe6] bg-white px-3 py-2 text-[11.5px] text-[#3a382f]",
            Components.mono_font()
          ]}
          data-testid="triggers-secret-value"
        >
          {@secret.secret}
        </div>
        <p :if={@secret.verify == "hmac_sha256"} class="m-0 mt-2 text-xs font-medium text-[#6f6d68]">
          {gettext(
            "Sign each call: the header x-mishka-timestamp holds the time in seconds, and x-mishka-signature holds sha256= and the HMAC-SHA256 of the time, a dot and the body, made with this secret."
          )}
        </p>
        <div class="mt-3 flex gap-2">
          <Components.action_button
            icon="copy"
            phx-click={
              LivePage.copy(Phoenix.LiveView.JS.push("copied", target: @myself), @secret.secret)
            }
            data-testid="triggers-secret-copy"
          >
            {gettext("Copy the secret")}
          </Components.action_button>
          <Components.action_button
            phx-click="hide_secret"
            phx-target={@myself}
            data-testid="triggers-secret-hide"
          >
            {gettext("I have kept it")}
          </Components.action_button>
        </div>
      </section>

      <section
        :if={is_nil(@builder) and @record.state == :draft}
        class="rounded-2xl border border-dashed border-[#dcdad3] bg-white px-[18px] py-4"
        data-testid="triggers-draft-card"
      >
        <.head icon={draft_card(@record).icon} title={draft_card(@record).title}>
          <Components.chip>{draft_card(@record).label}</Components.chip>
          <Components.chip>{gettext("From the builder")}</Components.chip>
        </.head>
        <p class="m-0 mt-2 text-xs font-medium text-[#6f6d68]">
          {gettext("It starts firing once the workflow is published.")}
        </p>
      </section>

      <section
        :for={trigger <- @triggers || []}
        class="rounded-2xl border border-[#ecebe6] bg-white px-[18px] py-4 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
        data-testid={"trigger-" <> trigger.id}
      >
        <div class="flex flex-wrap items-center gap-3">
          <.head
            icon={Words.module(trigger.type).info().icon}
            title={trigger.title}
            detail={Words.detail(trigger)}
          >
            <Components.chip>{Words.module(trigger.type).info().label}</Components.chip>
            <Components.chip :if={trigger.from_draft} testid="trigger-from-builder">
              {gettext("From the builder")}
            </Components.chip>
            <Components.chip
              :if={trigger.from_draft and is_binary(@starts[trigger.start_key])}
              testid="trigger-start"
            >
              {gettext("Start: {$start}", start: @starts[trigger.start_key])}
            </Components.chip>
            <Components.chip
              :if={trigger.trusted_at}
              testid="trigger-trusted"
              title={
                Said.trusted(
                  trigger,
                  @trusted_by[trigger.trusted_by_id],
                  SiteClock.zone(@record.site_id)
                )
              }
            >
              <Components.glyph name="shield" size={11} /> {gettext("Trusted source")}
            </Components.chip>
          </.head>
          <span class="text-right text-xs font-medium text-[#6f6d68]" data-testid="trigger-last">
            {Words.last(trigger, @in_memory_at)}<br />
            {Words.rests(@record) || Words.next(trigger)}
          </span>
          <span
            :if={trigger.type == "manual" and is_nil(Words.rests(@record))}
            class="text-right text-xs font-medium text-[#6f6d68]"
            data-testid="trigger-always-on"
          >
            {gettext("always on")}
          </span>
          <button
            :if={trigger.type != "manual"}
            type="button"
            phx-click="switch"
            phx-value-id={trigger.id}
            phx-target={@myself}
            disabled={!@may? or @rests != nil}
            title={@rests}
            aria-pressed={to_string(trigger.on)}
            aria-label={gettext("Turn this trigger on or off")}
            data-testid="trigger-switch"
            class={[
              "relative h-[22px] w-[38px] flex-none cursor-pointer rounded-xl border-0 p-0 transition-[background] duration-200 disabled:cursor-not-allowed disabled:opacity-60",
              trigger.on && "bg-[#4f4bcc]",
              !trigger.on && "bg-[#d9d7d0]"
            ]}
          >
            <span class={[
              "absolute top-[2px] h-[18px] w-[18px] rounded-full bg-white shadow-[0_1px_3px_rgba(30,28,24,0.25)] transition-[left] duration-200",
              trigger.on && "left-[18px]",
              !trigger.on && "left-[2px]"
            ]}></span>
          </button>
        </div>
        <p
          :if={Words.deep_stops(trigger, @today)}
          class="m-0 mt-2 text-xs font-semibold text-[#8a6414]"
          data-testid="trigger-deep-stops"
        >
          {Words.deep_stops(trigger, @today)}
        </p>
        <p
          :if={note = Words.not_asked(trigger)}
          class="m-0 mt-2 text-xs font-semibold text-[#8a6414]"
          data-testid="trigger-not-asked"
        >
          {note}
        </p>
        <p
          :if={Words.unmatched(trigger)}
          class="m-0 mt-2 text-xs font-medium text-[#6f6d68]"
          data-testid="trigger-unmatched"
        >
          {Words.unmatched(trigger)}
        </p>
        <p
          :if={signal = @unstarted[trigger.id]}
          class="m-0 mt-2 text-xs font-semibold text-[#8a6414] [overflow-wrap:anywhere]"
          data-testid="trigger-unstarted"
        >
          {Words.unstarted(signal)}
        </p>
        <p
          :if={not Words.copyable?(trigger)}
          class="m-0 mt-2 text-xs font-medium text-[#6f6d68]"
          data-testid="trigger-sealed"
        >
          {gettext(
            "The address holds the secret, so it was shown once, when the trigger was added. Make a new secret to see a new address."
          )}
        </p>
        <p
          :if={trigger.type == "webhook"}
          class="m-0 mt-2 text-xs font-medium text-[#6f6d68]"
          data-testid="trigger-words"
        >
          {whose_words(trigger)}
        </p>
        <p
          :if={trigger.from_draft and card_changed?(@record.draft, trigger)}
          class="m-0 mt-2 text-xs font-semibold text-[#8a6414]"
          data-testid="trigger-builder-changed"
        >
          {gettext(
            "The builder holds a change to this trigger. It applies when the workflow is published."
          )}
        </p>
        <div class="mt-3 flex flex-wrap items-center gap-2">
          <div
            class={[
              "min-w-0 flex-[1_1_300px] break-all rounded-[10px] border border-[#ecebe6] bg-[#faf9f6] px-[11px] py-2 text-[11.5px] text-[#4f4bcc]",
              Components.mono_font()
            ]}
            data-testid="trigger-code"
          >
            {Words.code(trigger, @host)}
          </div>
          <Components.action_button
            :if={Words.copyable?(trigger)}
            icon="copy"
            phx-click={
              LivePage.copy(
                Phoenix.LiveView.JS.push("copied", target: @myself),
                Words.code(trigger, @host)
              )
            }
            data-testid="trigger-copy"
          >
            {gettext("Copy")}
          </Components.action_button>
          <Components.action_button
            :if={@may? and trigger.type == "webhook"}
            icon="key"
            why={@rests}
            phx-click="ask_new_secret"
            phx-value-id={trigger.id}
            phx-target={@myself}
            data-testid="trigger-new-secret"
          >
            {gettext("Make a new secret")}
          </Components.action_button>
          <Components.action_button
            :if={@may_trust? and trigger.trusted_at == nil and Trusted.may(trigger) == :ok}
            icon="shield"
            why={@rests}
            phx-click="ask_trust"
            phx-value-id={trigger.id}
            phx-target={@myself}
            data-testid="trigger-trust"
          >
            {gettext("Trust it")}
          </Components.action_button>
          <Components.action_button
            :if={@may_trust? and trigger.trusted_at != nil}
            icon="shield"
            phx-click="untrust"
            phx-value-id={trigger.id}
            phx-target={@myself}
            data-testid="trigger-untrust"
          >
            {gettext("Stop trusting it")}
          </Components.action_button>
          <Components.action_button
            :if={@may? and LimitsWindow.limited?(trigger)}
            icon="shield"
            why={@rests}
            phx-click="limits"
            phx-value-id={trigger.id}
            phx-target={@myself}
            data-testid="trigger-limits"
          >
            {gettext("Limits")}
          </Components.action_button>
          <Components.action_button
            :if={@may? and LimitsWindow.tells_writer?(trigger)}
            icon="users"
            why={@rests}
            phx-click="writers"
            phx-value-id={trigger.id}
            phx-target={@myself}
            data-testid="trigger-known-writers"
          >
            {gettext("Known writers")}
          </Components.action_button>
          <Components.action_button
            icon="beaker"
            why={@rests}
            phx-click="test"
            phx-value-id={trigger.id}
            phx-target={@myself}
            data-testid="trigger-test"
          >
            {gettext("Send a test")}
          </Components.action_button>
          <Components.action_button
            :if={@may? and not trigger.from_draft}
            icon="edit"
            why={@rests}
            phx-click="edit"
            phx-value-id={trigger.id}
            phx-target={@myself}
            data-testid="trigger-edit"
          >
            {gettext("Edit")}
          </Components.action_button>
          <Components.action_button
            :if={trigger.from_draft}
            icon="edit"
            why={@rests}
            href={Routes.builder_path(@record.id)}
            class={Components.wide_only()}
            data-testid="trigger-edit-builder"
          >
            {gettext("Edit in the builder")}
          </Components.action_button>
          <button
            :if={@may? and not trigger.from_draft}
            type="button"
            phx-click="ask_remove"
            phx-value-id={trigger.id}
            phx-target={@myself}
            disabled={@rests != nil}
            title={@rests}
            aria-label={gettext("Remove this trigger")}
            data-testid="trigger-remove"
            class="disabled:cursor-not-allowed disabled:opacity-60 flex h-8 w-8 flex-none cursor-pointer items-center justify-center rounded-lg border border-[#f0dcd8] bg-[#fdf3f1] text-[#c0473d]"
          >
            <Components.glyph name="trash" size={14} />
          </button>
        </div>
      </section>

      <section
        :if={not by_hand?(@triggers || [])}
        class="rounded-2xl border border-[#ecebe6] bg-white px-[18px] py-4 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
        data-testid="trigger-by-hand"
      >
        <div class="flex flex-wrap items-center gap-3">
          <.head
            icon="play"
            title={gettext("By hand")}
            detail={gettext("Anyone who may run it can press Run now.")}
          >
            <Components.chip>{gettext("By hand")}</Components.chip>
          </.head>
          <span class="text-right text-xs font-medium text-[#6f6d68]" data-testid="trigger-by-hand-on">
            {Words.rests(@record) || gettext("always on")}
          </span>
        </div>
        <div class={[
          "mt-3 rounded-[10px] border border-[#ecebe6] bg-[#faf9f6] px-[11px] py-2 text-[11.5px] text-[#4f4bcc]",
          Components.mono_font()
        ]}>
          {gettext("Run now, in the admin")}
        </div>
      </section>

      <.form_window
        editing={@editing}
        record={@record}
        context={@context}
        round={@round}
        myself={@myself}
      />

      <LimitsWindow.limits trigger={@limiting} context={@context} round={@round} />
      <LimitsWindow.writers trigger={@knowing} context={@context} round={@round} />

      <.remove_window :if={@removing} removing={@removing} myself={@myself} />
      <.renew_window :if={@renewing} renewing={@renewing} myself={@myself} />
      <.trust_window :if={@trusting} trusting={@trusting} myself={@myself} />
    </div>
    """
  end

  attr(:icon, :string, required: true)
  attr(:title, :string, required: true)
  attr(:detail, :string, default: nil)
  slot(:inner_block)

  defp head(assigns) do
    ~H"""
    <span class="flex h-[38px] w-[38px] flex-none items-center justify-center rounded-xl bg-[#f2f1fc] text-[#4f4bcc]">
      <Components.glyph name={@icon} size={18} />
    </span>
    <div class="min-w-0 flex-[1_1_320px]">
      <div class="flex flex-wrap items-center gap-2">
        <span class="text-sm font-bold text-[#17161a]">{@title}</span>
        {render_slot(@inner_block)}
      </div>
      <div :if={@detail} class="mt-0.5 text-xs font-medium text-[#6f6d68]">{@detail}</div>
    </div>
    """
  end

  defp form_window(assigns) do
    trigger = if match?(%Trigger{}, assigns.editing), do: assigns.editing

    assigns =
      assign(assigns,
        window: @window,
        form_id: "trigger-form-#{assigns.round}",
        trigger: trigger,
        title: if(trigger, do: gettext("Edit the trigger"), else: gettext("Add a trigger"))
      )

    ~H"""
    <UIAdapter.window
      id={@window}
      icon="bolt"
      title={@title}
      sub={gettext("What starts \"{$name}\".", name: @record.name)}
      request_close={Windows.ask_close(@window)}
      class="sm:w-[min(720px,calc(100vw-48px))]"
    >
      <.live_component
        :if={@editing}
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={TriggerForm}
        current_user={@context.actor}
        submit={:external}
        defaults={
          @record.id
          |> TriggerForm.defaults(@trigger, @record.site_id)
          |> Map.put(:run_mode, @record.live_mode || @record.run_mode)
        }
        notify_dirty
      />
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button
          phx-click={Windows.ask_close(@window)}
          data-testid="trigger-form-cancel"
        >
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="trigger-form-save"
        >
          {gettext("Save the trigger")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  defp remove_window(assigns) do
    ~H"""
    <.overlay
      id="trigger-remove-window"
      close="cancel_remove"
      myself={@myself}
      testid="trigger-remove-window"
    >
      <h2 class={["m-0 text-lg font-semibold text-[#17161a]", Components.space_font()]}>
        {gettext("Remove this trigger?")}
      </h2>
      <p class="m-0 mt-2 text-[13px] font-medium text-[#3a382f]">
        {gettext("\"{$title}\" will start nothing any more. The workflow keeps its other triggers.",
          title: @removing.title
        )}
      </p>
      <div class="mt-4 flex justify-end gap-2">
        <Components.action_button
          phx-click="cancel_remove"
          phx-target={@myself}
          data-testid="trigger-remove-cancel"
        >
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:danger}
          phx-click="remove"
          phx-target={@myself}
          data-testid="trigger-remove-confirm"
        >
          {gettext("Remove it")}
        </Components.action_button>
      </div>
    </.overlay>
    """
  end

  defp whose_words(%{trusted_at: %DateTime{}}),
    do:
      gettext(
        "What it sends counts as this site's own words. What cannot be taken back still asks a person."
      )

  defp whose_words(trigger) do
    asks =
      gettext(
        "What it sends counts as words from outside the site: a step that opens an address it names, or sends its words on, asks a person first."
      )

    case Trusted.may(trigger) do
      :ok -> asks <> " " <> gettext("Trust it when only your own people write into that system.")
      {:error, why} -> asks <> " " <> why
    end
  end

  defp trust_window(assigns) do
    ~H"""
    <.overlay
      id="trigger-trust-window"
      close="cancel_trust"
      myself={@myself}
      testid="trigger-trust-window"
    >
      <h2 class={["m-0 text-lg font-semibold text-[#17161a]", Components.space_font()]}>
        {gettext("Trust \"{$title}\"?", title: @trusting.title)}
      </h2>
      <p class="m-0 mt-2 text-[13px] font-medium text-[#3a382f]">
        {gettext(
          "What it sends then counts as this site's own words, so a step that uses them runs by its level. Trust only a system that your own people write into. If customers can write into it, a note or a name, leave this off. What cannot be taken back asks a person either way."
        )}
      </p>
      <div class="mt-4 flex justify-end gap-2">
        <Components.action_button
          phx-click="cancel_trust"
          phx-target={@myself}
          data-testid="trigger-trust-cancel"
        >
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          phx-click="trust"
          phx-target={@myself}
          data-testid="trigger-trust-confirm"
        >
          {gettext("Trust it")}
        </Components.action_button>
      </div>
    </.overlay>
    """
  end

  defp renew_window(assigns) do
    ~H"""
    <.overlay
      id="trigger-new-secret-window"
      close="cancel_new_secret"
      myself={@myself}
      testid="trigger-new-secret-window"
    >
      <h2 class={["m-0 text-lg font-semibold text-[#17161a]", Components.space_font()]}>
        {gettext("Make a new secret?")}
      </h2>
      <p class="m-0 mt-2 text-[13px] font-medium text-[#3a382f]">
        {gettext(
          "The address and the signature of \"{$title}\" stop at once. Every service that calls it needs the new ones, which are shown once.",
          title: @renewing.title
        )}
      </p>
      <div class="mt-4 flex justify-end gap-2">
        <Components.action_button
          phx-click="cancel_new_secret"
          phx-target={@myself}
          data-testid="trigger-new-secret-cancel"
        >
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:danger}
          phx-click="new_secret"
          phx-target={@myself}
          data-testid="trigger-new-secret-confirm"
        >
          {gettext("Make a new secret")}
        </Components.action_button>
      </div>
    </.overlay>
    """
  end

  attr(:id, :string, required: true)
  attr(:close, :string, required: true)
  attr(:myself, :any, required: true)
  attr(:testid, :string, required: true)
  slot(:inner_block, required: true)

  defp overlay(assigns) do
    ~H"""
    <div
      id={@id}
      class="fixed inset-0 z-50 flex items-start justify-center overflow-y-auto p-4 sm:p-10"
      phx-window-keydown={@close}
      phx-key="Escape"
      phx-target={@myself}
      role="dialog"
      aria-modal="true"
      data-testid={@testid}
    >
      <div
        class="fixed inset-0 bg-[rgba(23,22,26,0.35)]"
        phx-click={@close}
        phx-target={@myself}
        data-testid={@testid <> "-backdrop"}
      >
      </div>
      <div class="relative w-full max-w-[720px] rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_20px_60px_rgba(30,28,24,0.25)]">
        {render_slot(@inner_block)}
      </div>
    </div>
    """
  end
end
