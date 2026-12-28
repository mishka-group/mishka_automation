# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Agents.Machine do
  @moduledoc """
  One machine a coding agent works on (#71, design board Machine) at
  `/admin/dashboard/automation/agents/machines/:id?tab=`: its state and kind, a banner for a state
  that needs a word, four numbers, and the tabs of `automation.agents.machine`
  (`MishkaAutomation.Hooks.MachinePage`).

  Whoever holds `automation:agents:write` renames it, sets its limits, pauses it, pairs it and makes
  its new key; its owner may unpair it too. Unpairing and a new key ask why, and unpairing has an
  Undo until its key is ended for good (`MishkaAutomation.CodingMachine`). A site admin opens their
  site's machines, a master those of any site by the address.

  Live: it follows the site's machines and the hub's calls, and reads the machine again once a
  minute, since one that stops calling says nothing.

  ## Test ids

  `automation-agent-machine-page`, `agent-machine-not-here`, `agents-off`, `machine-pill`,
  `machine-kind`, `machine-back`, `machine-pair`, `machine-rename`, `machine-limits`, `machine-pause`,
  `machine-unpair`, `machine-restart`, `machine-banner` (with `data-state`), `machine-banner-act`,
  `machine-stat-steps`, `machine-stat-tasks`, `machine-stat-cost`, `machine-stat-seen`,
  `machine-form-window`, `machine-form-save`, `machine-runner-drawer`; the tabs' in
  `MishkaAutomationWeb.Coding.MachineTabs`, the new code's in `MishkaAutomationWeb.Coding.Pairing`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission,
      MishkaAutomationWeb.SidebarMenu.permissions("automation.agents.machine")}}
  )

  on_mount({MishkaAutomationWeb.RecordSite, :machine})
  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{Coding, CodingMachine, Topics}
  alias MishkaAutomation.Coding.Dispatch.Ready
  alias MishkaAutomation.Coding.Machines
  alias MishkaAutomation.Coding.Machines.{Download, EditForm, Price, Steps, UnpairForm, Work}
  alias MishkaAutomationWeb.Coding.{MachineTabs, MachineWords, Pairing, Parts}
  alias MishkaAutomationWeb.{Components, Live, RecordSite, Routes, UIAdapter}
  alias MishkaAutomationWeb.Hub.Calls
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, RecordPage, Windows}
  alias MishkaGervaz.Toast

  @page MishkaAutomation.Events.machine_page()
  @window "machine-form-window"
  @unpair "machine-unpair-window"
  @runner "machine-runner-drawer"

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    user = AccessPermissions.with_permissions(socket.assigns.current_user)

    new_socket =
      socket
      |> assign(page_title: gettext("Machine"), current_user: user, at: Helpers.uuid(id))
      |> assign(on?: Coding.on?(user.site_id), may_write?: Pairing.may_write?(user))
      |> assign(part: nil, unpairing: nil, form_round: 0, dirty?: false, call: nil, tab: nil)
      |> assign(work: nil, log: "all", kind: "all", steps_shown: Steps.per(), moved: nil)
      |> assign(steps: %{rows: [], here: 0, more?: false})
      |> Pairing.attach()
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round, inline: [MachineTabs.form()])
      |> Leave.attach(params: ["tab"])
      |> Toast.attach()
      |> load()
      |> with_steps()
      |> Parts.look_again()
      |> Live.tables(&topics/1, &load/1, halt: false)

    {:ok, new_socket}
  end

  # The key its agent signs in with is one of the hub's: revoked there, the machine says so.
  defp topics(site_id),
    do: Topics.coding(site_id) ++ Topics.hub_calls(site_id) ++ Topics.hub_clients(site_id)

  defp load(%{assigns: %{on?: true, at: id, current_user: user}} = socket) when is_binary(id) do
    case CodingMachine.of(id, user, MachineWords.loads()) do
      {:ok, machine} -> found(socket, machine)
      {:error, _gone} -> missing(socket)
    end
  end

  defp load(socket), do: missing(socket)

  defp missing(socket), do: assign(socket, machine: nil, tabs: [], context: %{})

  defp found(%{assigns: %{current_user: user}} = socket, machine) do
    context = %{actor: user, site_id: machine.site_id, record: machine}

    assign(socket,
      machine: machine,
      page_title: to_string(machine.name),
      context: context,
      work: Work.read(machine, user),
      may_unpair?: socket.assigns.may_write? or machine.owner_id == user.id,
      tabs: PageParts.all(@page, :tab, context)
    )
  end

  # Read with the page, after its own presses and once a minute, not at each call of its agent.
  defp with_steps(%{assigns: %{machine: nil}} = socket), do: socket

  defp with_steps(
         %{assigns: %{machine: machine, current_user: user, steps_shown: shown}} = socket
       ),
       do: assign(socket, :steps, Steps.read(machine, user, shown))

  @impl true
  def handle_params(params, _uri, socket) do
    new_socket =
      assign(socket,
        tab: RecordPage.tab(socket.assigns.tabs, params),
        log: Helpers.pick(params["log"], ~w(all refused), "all"),
        kind: Helpers.pick(params["kind"], ~w(all factory step eval), "all"),
        dirty?: false
      )

    {:noreply, new_socket}
  end

  ## Presses

  @impl true
  def handle_event("hub_call_open", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, Calls.open(socket, id)}

  def handle_event("machine_runner", _params, socket),
    do: {:noreply, Windows.open(socket, @runner, :drawer)}

  def handle_event(event, params, %{assigns: %{machine: %{} = machine}} = socket),
    do: {:noreply, press(event, params, machine, socket)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp press(
         "machine_edit",
         %{"part" => part},
         _machine,
         %{assigns: %{may_write?: true}} = socket
       )
       when part in ~w(name limits),
       do: socket |> assign(:part, part) |> Windows.open(@window)

  defp press("machine_price", _params, machine, %{assigns: %{may_write?: true}} = socket),
    do: push_patch(socket, to: Routes.machine_path(machine.id, "settings"))

  defp press("machine_code", _params, machine, %{assigns: %{may_write?: true}} = socket) do
    case CodingMachine.change(machine, :new_code, %{}, socket.assigns.current_user) do
      {:ok, machine} ->
        socket |> load() |> Pairing.show(machine)

      {:error, _error} ->
        Toast.push(socket, :warn, gettext("No new code was made. It may be paired by now."))
    end
  end

  defp press("machine_pause", _params, machine, socket) do
    confirm = [
      title: gettext("Pause \"{$name}\"?", name: machine.name),
      body:
        gettext("It takes no new task. A task it holds now goes on.") <>
          " " <> MachineWords.off(machine) <> ".",
      tone: :warn,
      confirm_label: gettext("Pause it")
    ]

    Ask.ask(socket, confirm, machine, "machine_paused")
  end

  defp press("machine_paused", _params, machine, socket) do
    did(socket, machine, :pause, %{}, gettext("\"{$name}\" is paused.", name: machine.name),
      undo: "machine_resume"
    )
  end

  defp press("machine_resume", _params, machine, socket) do
    did(
      socket,
      machine,
      :resume,
      %{},
      gettext("\"{$name}\" takes work again.", name: machine.name)
    )
  end

  defp press("machine_restart", _params, machine, socket) do
    confirm = [
      title: gettext("Restart the runner of \"{$name}\"?", name: machine.name),
      body:
        gettext(
          "It ends the program of each agent it has and starts it again in the same conversation. No task is lost."
        ),
      confirm_label: gettext("Restart it")
    ]

    Ask.ask(socket, confirm, machine, "machine_restarted")
  end

  defp press("machine_restarted", _params, machine, socket) do
    did(
      socket,
      machine,
      :restart,
      %{},
      gettext("The runner of \"{$name}\" restarts its agents at its next call.",
        name: machine.name
      )
    )
  end

  defp press("machine_unpair", _params, machine, %{assigns: %{may_unpair?: true}} = socket),
    do: socket |> assign(:unpairing, Machines.other_use(machine)) |> Windows.open(@unpair)

  defp press("machine_undo", _params, machine, socket) do
    did(
      socket,
      machine,
      :undo_unpair,
      %{},
      gettext("\"{$name}\" is paired again.", name: machine.name)
    )
  end

  defp press("machine_new_key", _params, machine, socket) do
    confirm = [
      title: gettext("Make a new key for \"{$name}\"?", name: machine.name),
      body:
        MachineWords.key_ends(machine, Machines.other_use(machine)) <>
          " " <>
          gettext(
            "The machine drops off until it is paired again. Use this when the machine was lost or its key may have leaked. This cannot be taken back."
          ),
      tone: :danger,
      confirm_label: gettext("Make a new key"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("The laptop was left on a train"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, machine, "machine_rekeyed")
  end

  defp press("machine_rekeyed", %{"reason" => why}, machine, socket) do
    case CodingMachine.change(machine, :new_key, %{why: why}, socket.assigns.current_user) do
      {:ok, machine} ->
        socket
        |> load()
        |> Pairing.show(machine)
        |> Toast.push(
          :warn,
          gettext("The old key was revoked. Pair the machine again with the new code.")
        )

      {:error, _error} ->
        not_changed(socket)
    end
  end

  defp press("machine_steps_more", _params, _machine, socket),
    do: socket |> update(:steps_shown, &(&1 + Steps.per())) |> with_steps()

  defp press("machine_step_model", %{"step" => id}, _machine, socket) do
    with_step(socket, id, fn row ->
      confirm = [
        title: gettext("Run \"{$step}\" on the API model?", step: row.step),
        body:
          gettext(
            "From the next run, this step of \"{$workflow}\" uses the model of the site and its cost goes to the budget of the workflow. It makes a new draft version of the workflow.",
            workflow: row.workflow
          ),
        confirm_label: gettext("Use the API model")
      ]

      Ask.ask(socket, confirm, row, "machine_step_moved", %{"step" => id})
    end)
  end

  defp press("machine_step_moved", %{"step" => id}, machine, socket),
    do: with_step(socket, id, &moved(socket, machine, &1, :model))

  defp press("machine_step_here", %{"step" => id}, machine, socket),
    do: with_step(socket, id, &moved(socket, machine, &1, :here))

  defp press("machine_step_undo", _params, machine, %{assigns: %{moved: {way, id}}} = socket) do
    back = if way == :model, do: :here, else: :model
    with_step(socket, id, &moved(socket, machine, &1, back, []))
  end

  defp press("machine_discard", _params, _machine, %{assigns: %{dirty?: true}} = socket) do
    socket
    |> assign(dirty?: false, dirty_inline: MapSet.new())
    |> update(:form_round, &(&1 + 1))
    |> Toast.push(:info, gettext("Your changes were discarded."))
  end

  defp press("machine_discard", _params, _machine, socket),
    do: Toast.push(socket, :info, gettext("There is nothing to discard."))

  defp press(event, params, _machine, socket), do: Pairing.press(event, params, socket) || socket

  defp with_step(socket, id, fun) do
    case Enum.find(socket.assigns.steps.rows, &(&1.id == id)) do
      nil -> socket
      row -> fun.(row)
    end
  end

  # The workflow's own policies decide who may change its step.
  defp moved(socket, machine, row, way, opts \\ [undo: "machine_step_undo"]) do
    done =
      case way do
        :model -> Steps.use_model(machine, row, socket.assigns.current_user)
        :here -> Steps.run_here(machine, row, socket.assigns.current_user)
      end

    new_socket = socket |> assign(:moved, {way, row.id}) |> with_steps()

    case done do
      {:live, _number} ->
        Toast.push(new_socket, :ok, moved_text(way, row, machine), opts)

      {:draft, why} ->
        Toast.push(
          new_socket,
          :warn,
          gettext("\"{$workflow}\" is changed in its draft, not in what runs. {$why}",
            workflow: row.workflow,
            why: why
          ),
          opts
        )

      {:error, why} ->
        Toast.push(new_socket, :error, why)
    end
  end

  defp moved_text(:model, row, _machine),
    do: gettext("\"{$step}\" uses the API model from the next run.", step: row.step)

  defp moved_text(:here, row, machine),
    do: gettext(~s("{$step}" runs on "{$name}" again.), step: row.step, name: machine.name)

  # The resource's policies decide; the page only hides what the person may not press.
  defp did(socket, machine, action, params, text, opts \\ []) do
    case CodingMachine.change(machine, action, params, socket.assigns.current_user) do
      {:ok, _machine} -> socket |> load() |> Toast.push(:ok, text, opts)
      {:error, _error} -> not_changed(socket)
    end
  end

  defp not_changed(socket),
    do:
      socket
      |> load()
      |> Toast.push(
        :error,
        gettext("Nothing was changed. The machine may have changed meanwhile.")
      )

  ## What the page hears

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket),
    do: {:noreply, socket |> Pairing.heard(message) |> LivePage.heard_row(message, %{}, &load/1)}

  def handle_info(:coding_look_again, socket),
    do: {:noreply, socket |> load() |> with_steps() |> Parts.look_again()}

  def handle_info({:toast_undo, event}, %{assigns: %{machine: %{} = machine}} = socket),
    do: {:noreply, press(event, %{}, machine, socket)}

  def handle_info({:form_dirty, _form, dirty?}, socket),
    do: {:noreply, assign(socket, :dirty?, dirty?)}

  def handle_info({:form_saved, :create, %EditForm{} = form}, socket) do
    new_socket =
      socket
      |> Windows.close(@window)
      |> assign(part: nil, dirty?: false, dirty_inline: MapSet.new())
      |> update(:form_round, &(&1 + 1))
      |> load()
      |> Toast.push(:ok, saved(form))

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %UnpairForm{machine: machine} = form}, socket) do
    new_socket =
      socket
      |> Windows.close(@unpair)
      |> assign(:unpairing, nil)
      |> update(:form_round, &(&1 + 1))
      |> load()
      |> Toast.push(
        :ok,
        unpaired(form, machine),
        undo(machine) ++
          [navigate: Routes.agents_path(), link_label: gettext("Back to Coding agents")]
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, UnpairForm}, socket),
    do: {:noreply, socket |> Windows.close(@unpair) |> assign(:unpairing, nil)}

  def handle_info({:form_cancelled, EditForm}, socket),
    do: {:noreply, socket |> Windows.close(@window) |> assign(:part, nil)}

  def handle_info(_message, socket), do: {:noreply, socket}

  # The place of the server runner is free at once (`MishkaAutomation.CodingMachine`, `:unpair`).
  defp undo(%{kind: :server}), do: []
  defp undo(_machine), do: [undo: "machine_undo"]

  defp unpaired(%{keep_key: true}, machine),
    do: gettext("\"{$name}\" was unpaired. Its key goes on.", name: machine.name)

  defp unpaired(_form, machine), do: gettext("\"{$name}\" was unpaired.", name: machine.name)

  defp saved(%{part: :name, machine: machine}),
    do: gettext("It is called \"{$name}\" now.", name: machine.name)

  defp saved(%{part: :limits, machine: machine}),
    do: gettext("The limits of \"{$name}\" are saved.", name: machine.name)

  defp saved(_all), do: gettext("The settings of this machine are saved.")

  ## The page

  @impl true
  def render(%{machine: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-agent-machine-page">
      <Parts.off :if={!@on?} />
      <RecordPage.not_here
        :if={@on?}
        title={gettext("This machine is not here")}
        text={
          RecordSite.why(
            @current_user,
            gettext("It may have been removed, or the address may be wrong.")
          )
        }
        back={gettext("Back to Coding agents")}
        navigate={Routes.agents_path()}
        testid="agent-machine-not-here"
      />
    </div>
    """
  end

  def render(assigns) do
    path = Routes.machine_path(assigns.machine.id)
    tab = (assigns.tab && %{"tab" => assigns.tab.key}) || %{}

    assigns =
      assigns
      |> assign(
        :tab_links,
        assigns.tabs
        |> RecordPage.tab_links(assigns.machine, path, tab)
        |> Enum.map(&counted(&1, assigns))
      )
      |> assign(
        :part_context,
        Map.merge(
          assigns.context,
          Map.take(assigns, [:may_write?, :form_round, :dirty?, :log, :kind, :work, :steps])
        )
      )

    ~H"""
    <div
      class={["flex flex-col gap-4", Components.design_text()]}
      data-testid="automation-agent-machine-page"
    >
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <RecordPage.frame
        title={to_string(@machine.name)}
        trail={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("Coding agents"), navigate: Routes.agents_path()},
          %{label: gettext("Machine")}
        ]}
        title_class={Components.serif_font()}
        testid="machine"
      >
        <:pill>
          <Components.pill entry={MachineWords.state(@machine)} testid="machine-pill" />
          <Components.chip testid="machine-kind">{MachineWords.kind(@machine)}</Components.chip>
          <Components.site_label :if={is_nil(@current_user.site_id)} name={@machine.site.name} />
        </:pill>
        <:sub>
          {gettext("{$line}. What it took, what it did, and which steps run on it.",
            line: MachineWords.line(@machine)
          )}
        </:sub>
        <:actions>
          <.actions machine={@machine} may_write?={@may_write?} may_unpair?={@may_unpair?} />
        </:actions>

        <.banner machine={@machine} may_write?={@may_write?} may_unpair?={@may_unpair?} />
        <.stats machine={@machine} work={@work} steps={@steps} />
        <RecordPage.tabs
          tabs={@tab_links}
          tab={@tab && @tab.key}
          guard={Windows.inline_dirty?(assigns)}
        />
        <PageParts.part
          :if={@tab}
          part={@tab}
          id={"machine-tab-" <> @tab.key}
          record={@machine}
          context={@part_context}
        />
      </RecordPage.frame>

      <.form_window
        :if={@part}
        part={@part}
        round={@form_round}
        machine={@machine}
        user={@current_user}
      />
      <.unpair_window
        :if={@unpairing}
        other={@unpairing}
        round={@form_round}
        machine={@machine}
        steps={@steps}
        user={@current_user}
      />
      <Pairing.drawer new_code={@new_code} here={@machine.id} />
      <.runner_drawer machine={@machine} />
      <Calls.drawer
        call={@call}
        refused_note={
          gettext("The hub refused this call. The tool policy of the site decides, not the machine.")
        }
      />
      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  # The numbers of its tasks and steps are read with the page, so the tabs ask for nothing more.
  defp counted(%{key: "tasks"} = link, %{work: %{all: count}}), do: %{link | count: count}
  defp counted(%{key: "steps"} = link, %{steps: %{here: count}}), do: %{link | count: count}
  defp counted(link, _read), do: link

  attr(:machine, :map, required: true)
  attr(:may_write?, :boolean, required: true)
  attr(:may_unpair?, :boolean, required: true)

  defp actions(assigns) do
    ~H"""
    <Parts.back testid="machine-back" />
    <Components.action_button
      :if={@may_write? and @machine.state == :not_paired}
      variant={:primary}
      icon="plug"
      phx-click="machine_code"
      data-testid="machine-pair"
    >
      {gettext("Pair it")}
    </Components.action_button>
    <Components.action_button
      :if={@may_write? and @machine.state not in [:not_paired, :unpaired]}
      icon="edit"
      class="h-10!"
      phx-click="machine_edit"
      phx-value-part="name"
      data-testid="machine-rename"
    >
      {gettext("Rename")}
    </Components.action_button>
    <Components.action_button
      :if={@may_write? and @machine.state not in [:not_paired, :unpaired]}
      icon="sliders"
      class="h-10!"
      phx-click="machine_edit"
      phx-value-part="limits"
      data-testid="machine-limits"
    >
      {gettext("Limits")}
    </Components.action_button>
    <Components.action_button
      :if={@may_write? and @machine.state in [:connected, :idle]}
      icon="pause"
      class="h-10!"
      phx-click="machine_pause"
      data-testid="machine-pause"
    >
      {gettext("Pause it")}
    </Components.action_button>
    <Components.action_button
      :if={@may_write? and @machine.state == :paused}
      icon="play"
      class="h-10!"
      phx-click="machine_resume"
      data-testid="machine-pause"
    >
      {gettext("Take work again")}
    </Components.action_button>
    <Components.action_button
      :if={
        @may_unpair? and @machine.state != :unpaired and
          (@machine.kind == :server or @machine.state != :not_paired)
      }
      variant={:danger_outline}
      icon="x"
      phx-click="machine_unpair"
      data-testid="machine-unpair"
    >
      {gettext("Unpair")}
    </Components.action_button>
    <Components.action_button
      :if={@may_write? and @machine.kind != :mcp and @machine.state in [:connected, :idle, :paused]}
      icon="refresh"
      class="h-10!"
      disabled={@machine.restart_at != nil}
      title={@machine.restart_at && gettext("It is asked to. It hears it at its next call.")}
      phx-click="machine_restart"
      data-testid="machine-restart"
    >
      {gettext("Restart the runner")}
    </Components.action_button>
    """
  end

  attr(:machine, :map, required: true)
  attr(:may_write?, :boolean, required: true)
  attr(:may_unpair?, :boolean, required: true)

  defp banner(assigns) do
    assigns = assign(assigns, :says, says(assigns.machine))

    ~H"""
    <div :if={@says} data-state={@machine.state}>
      <Components.banner tone={@says.tone} icon={@says.icon} testid="machine-banner">
        <b class="block text-[15px] font-semibold text-[#17161a]">{@says.title}</b>
        {@says.text}
        <:actions :if={
          @says[:act] && (@may_write? or (@says.event == "machine_undo" and @may_unpair?))
        }>
          <Components.action_button phx-click={@says.event} data-testid="machine-banner-act">
            {@says.act}
          </Components.action_button>
        </:actions>
      </Components.banner>
    </div>
    """
  end

  # It never connected, so there was no key to end.
  defp says(%{state: :unpaired, paired_at: nil} = machine) do
    ended? = machine.closed_at != nil

    %{
      tone: :bad,
      icon: "x",
      title: gettext("This machine was unpaired"),
      text: gettext("It had not connected yet. The reason: {$why}", why: machine.unpaired_why),
      act: if(ended?, do: gettext("Pair it again"), else: gettext("Undo")),
      event: if(ended?, do: "machine_code", else: "machine_undo")
    }
  end

  defp says(%{state: :unpaired, closed_at: nil, key_kept: true} = machine),
    do: %{
      tone: :bad,
      icon: "x",
      title: gettext("This machine was unpaired"),
      text:
        gettext("It gets no more work; the key of its agent goes on. The reason: {$why}",
          why: machine.unpaired_why
        ),
      act: gettext("Undo"),
      event: "machine_undo"
    }

  defp says(%{state: :unpaired, key_kept: true} = machine),
    do: %{
      tone: :bad,
      icon: "x",
      title: gettext("This machine was unpaired"),
      text:
        gettext("The key of its agent goes on. The reason: {$why} Pair it again to use it.",
          why: machine.unpaired_why
        ),
      act: gettext("Pair it again"),
      event: "machine_code"
    }

  defp says(%{state: :unpaired, closed_at: nil} = machine),
    do: %{
      tone: :bad,
      icon: "x",
      title: gettext("This machine was unpaired"),
      text: gettext("Its key no longer works. The reason: {$why}", why: machine.unpaired_why),
      act: gettext("Undo"),
      event: "machine_undo"
    }

  defp says(%{state: :unpaired} = machine),
    do: %{
      tone: :bad,
      icon: "x",
      title: gettext("This machine was unpaired"),
      text:
        gettext("Its key ended for good. The reason: {$why} Pair it again to use it.",
          why: machine.unpaired_why
        ),
      act: gettext("Pair it again"),
      event: "machine_code"
    }

  defp says(%{state: :not_paired}),
    do: %{
      tone: :info,
      icon: "plug",
      title: gettext("Not paired yet"),
      text:
        gettext(
          "Its last code ended before it was used. Make a new one, and run the command on the machine."
        ),
      act: gettext("Pair it"),
      event: "machine_code"
    }

  defp says(%{state: :waiting} = machine),
    do: %{
      tone: :warn,
      icon: "clock",
      title: gettext("Waiting for its first call"),
      text:
        gettext(
          "Its {$ends}. Run the command on the machine. Until then nothing can be sent to it. A code is shown once: showing the command again makes a new one.",
          ends: MachineWords.code_ends(machine)
        ),
      act: gettext("Show the command"),
      event: "machine_code"
    }

  defp says(%{state: :paused} = machine),
    do: %{
      tone: :mute,
      icon: "pause",
      title: gettext("Paused"),
      text: gettext("It takes no new task.") <> " " <> MachineWords.off(machine) <> ".",
      act: gettext("Take work again"),
      event: "machine_resume"
    }

  defp says(%{state: :key_ended} = machine),
    do: %{
      tone: :bad,
      icon: "key",
      title: gettext("Its key does not work any more"),
      text:
        gettext(
          "The key \"{$name}\" was revoked or ended on the MCP hub, so its agent cannot call. Give the machine a new key and pair it again.",
          name: machine.key_name || ""
        ),
      act: gettext("Make a new key"),
      event: "machine_new_key"
    }

  defp says(%{state: :idle, kind: :mcp} = machine),
    do: %{
      tone: :mute,
      icon: "clock",
      title:
        gettext("The agent does not call. Its last call was {$when}.",
          when: MachineWords.seen(machine)
        ),
      text: gettext("A task it claimed does not move until the agent calls again.")
    }

  defp says(%{state: :idle} = machine),
    do: %{
      tone: :mute,
      icon: "clock",
      title:
        gettext("The runner does not call. It was last seen {$when}.",
          when: MachineWords.seen(machine)
        ),
      text: gettext("Start it again on the machine. Its key still works.")
    }

  defp says(%{state: :connected, kind: kind} = machine) when kind != :mcp do
    case Ready.of(machine) do
      {:ok, _ready} ->
        nil

      {:error, why} ->
        if checks_only?(machine), do: only_checks(machine, why), else: lacks(machine, why)
    end
  end

  defp says(_machine), do: nil

  # The server runner checks what agents hand in with its sandbox alone, so a model it lacks is no fault.
  defp checks_only?(%{kind: :server, boxes: [_ | _]} = machine),
    do: not Ready.old_runner?(machine)

  defp checks_only?(_machine), do: false

  defp only_checks(machine, why),
    do:
      Map.merge(
        way_out(machine, why),
        %{
          tone: :mute,
          icon: "shield",
          title: gettext("It runs the checks and starts no agent"),
          text:
            gettext("{$why} Only a step that an agent does here needs that. The checks do not.",
              why: why
            )
        }
      )

  defp lacks(machine, why),
    do:
      Map.merge(
        %{tone: :warn, icon: "warn", title: gettext("It gets no tasks yet"), text: why},
        way_out(machine, why)
      )

  defp way_out(machine, why) do
    if why == Ready.no_price(Price.model(machine)),
      do: %{act: gettext("Say what it costs"), event: "machine_price"},
      else: newer(machine)
  end

  # Only a released runner can be put over an old one.
  defp newer(machine) do
    if Ready.old_runner?(machine) && Download.released(),
      do: %{act: gettext("Get the new runner"), event: "machine_runner"},
      else: %{}
  end

  attr(:machine, :map, required: true)
  attr(:work, :map, required: true)
  attr(:steps, :map, required: true)

  defp stats(assigns) do
    ~H"""
    <div class="grid grid-cols-4 gap-3 max-[980px]:grid-cols-2">
      <Components.stat_tile
        :if={@machine.kind == :server}
        label={gettext("Sessions now")}
        value={@work.on_it}
        note={gettext("the checks that run now")}
        testid="machine-stat-steps"
      />
      <Components.stat_tile
        :if={@machine.kind != :server}
        label={gettext("Steps set to run here")}
        value={steps_count(@steps)}
        note={steps_note(@steps)}
        testid="machine-stat-steps"
      />
      <Components.stat_tile
        label={gettext("Tasks today")}
        value={@work.today.all}
        note={MachineWords.today(@work)}
        testid="machine-stat-tasks"
      />
      <Components.stat_tile
        :if={@machine.kind != :mcp}
        label={gettext("Cost on the site key")}
        value="$0.00"
        note={gettext("the key on this machine pays")}
        testid="machine-stat-cost"
      />
      <Components.stat_tile
        :if={@machine.kind == :mcp}
        label={gettext("Cost on the site key")}
        value="$0.00"
        note={gettext("it uses its own login or key")}
        testid="machine-stat-cost"
      />
      <Components.stat_tile
        label={gettext("Last seen")}
        value={MachineWords.seen(@machine)}
        note={seen_note(@machine)}
        testid="machine-stat-seen"
      />
    </div>
    """
  end

  defp steps_count(%{here: here, more?: true}), do: gettext("{$count :number}+", count: here)
  defp steps_count(%{here: here}), do: here

  defp steps_note(%{here: 0}), do: gettext("no workflow names it")

  defp steps_note(%{rows: rows}) do
    count =
      rows |> Enum.reject(&(&1.state == :moved)) |> Enum.uniq_by(& &1.workflow_id) |> length()

    ngettext("in {$count} workflow", "in {$count} workflows", count, count: count)
  end

  defp seen_note(%{state: :waiting} = machine), do: MachineWords.code_ends(machine)
  defp seen_note(%{state: :not_paired}), do: gettext("waiting for its first call")

  # An agent that a person starts calls when it works and says nothing when it leaves, so only its last
  # call is known.
  defp seen_note(%{kind: kind} = machine) do
    case {kind, MachineWords.open?(machine)} do
      {:mcp, true} -> gettext("its agent's last call")
      {:mcp, false} -> gettext("its agent does not call")
      {_runner, true} -> gettext("the runner calls every 10 s")
      {_runner, false} -> gettext("the runner does not call")
    end
  end

  attr(:other, :map, required: true)
  attr(:round, :integer, required: true)
  attr(:machine, :map, required: true)
  attr(:steps, :map, required: true)
  attr(:user, :map, required: true)

  defp unpair_window(assigns) do
    assigns = assign(assigns, form_id: "machine-unpair-#{assigns.round}", resource: UnpairForm)

    ~H"""
    <UIAdapter.window
      id="machine-unpair-window"
      icon="plug"
      title={gettext("Unpair \"{$name}\"?", name: @machine.name)}
      sub={unpair_sub(@steps)}
      request_close={Windows.ask_close("machine-unpair-window")}
      class="sm:w-[min(560px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={
          %{
            machine_id: @machine.id,
            keyed: to_string(is_binary(@machine.key_name)),
            ends: MachineWords.key_ends(@machine, @other),
            goes_on: MachineWords.key_goes_on(@machine)
          }
        }
      />
      <:footer>
        <span class="min-w-0 flex-1 basis-[220px] text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("Its open tasks go back to the list.")} {undo_line(@machine)}
        </span>
        <Components.action_button phx-click={Windows.ask_close("machine-unpair-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          class="border-[#f0d5dc]! text-[#a23a52]!"
          type="submit"
          form={@form_id <> "-form"}
          phx-disable-with={gettext("Saving…")}
          data-testid="machine-unpair-save"
        >
          {gettext("Unpair it")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  defp undo_line(%{kind: :server}), do: gettext("This cannot be taken back.")

  defp undo_line(_machine),
    do:
      gettext("You can undo this for {$minutes} minutes.", minutes: CodingMachine.undo_minutes())

  defp unpair_sub(%{here: 0}),
    do: gettext("It leaves the list. To use the machine again, pair it with a new code.")

  # A step waits for this machine alone: another one paired later, by any name, is another machine.
  defp unpair_sub(%{here: here}),
    do:
      ngettext(
        "It leaves the list. {$count} step is set to run here: it uses the API model from now on, or stops where you did not allow that.",
        "It leaves the list. {$count} steps are set to run here: they use the API model from now on, or stop where you did not allow that.",
        here,
        count: here
      )

  attr(:part, :string, required: true)
  attr(:round, :integer, required: true)
  attr(:machine, :map, required: true)
  attr(:user, :map, required: true)

  defp form_window(assigns) do
    assigns = assign(assigns, form_id: "machine-form-#{assigns.round}", resource: EditForm)

    ~H"""
    <UIAdapter.window
      id="machine-form-window"
      icon={(@part == "name" && "edit") || "sliders"}
      title={
        (@part == "name" && gettext("Rename this machine")) ||
          gettext("Limits of \"{$name}\"", name: @machine.name)
      }
      sub={
        (@part == "name" && gettext("The name shows on steps, tasks and in the activity log.")) ||
          gettext("How much work it may take, and what happens when it is off.")
      }
      request_close={Windows.ask_close("machine-form-window")}
      class={
        (@part == "name" && "sm:w-[min(520px,calc(100vw-48px))]") ||
          "sm:w-[min(640px,calc(100vw-48px))]"
      }
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={MachineTabs.form_values(@machine, @part)}
      />
      <:footer>
        <Components.action_button phx-click={Windows.ask_close("machine-form-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          phx-disable-with={gettext("Saving…")}
          data-testid="machine-form-save"
        >
          {(@part == "name" && gettext("Save the name")) || gettext("Save the limits")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  attr(:machine, :map, required: true)

  defp runner_drawer(assigns) do
    assigns = assign(assigns, :release, Download.released())

    ~H"""
    <UIAdapter.drawer
      id="machine-runner-drawer"
      title={runner_title(@machine)}
      sub={runner_sub(@machine)}
      icon="plug"
      request_close={Windows.ask_close("machine-runner-drawer")}
      data-testid="machine-runner-drawer"
    >
      <div class="flex flex-col gap-4">
        <Components.drawer_note :if={is_nil(@release)}>
          {gettext(
            "The runner's download is not released yet. Once it is, pair it as a machine of its own, of the kind \"A runner takes signed tasks\"."
          )}
        </Components.drawer_note>
        <Components.drawer_note :if={@release && @machine.kind == :mcp}>
          {gettext(
            "Pair it as a machine of its own, of the kind \"A runner takes signed tasks\": press \"Pair a machine\" on the page Coding agents. The window then shows how to download it."
          )}
        </Components.drawer_note>
        <Components.drawer_section
          :if={@release && @machine.kind != :mcp}
          title={gettext("On the machine")}
        >
          <Pairing.update_steps release={@release} />
        </Components.drawer_section>
        <Components.drawer_section :if={@machine.kind == :mcp} title={gettext("What changes")}>
          <Components.drawer_list items={runner_changes()} />
        </Components.drawer_section>
      </div>
      <:actions>
        <Components.action_button phx-click={Windows.ask_close("machine-runner-drawer")}>
          {gettext("Close")}
        </Components.action_button>
      </:actions>
    </UIAdapter.drawer>
    """
  end

  defp runner_title(%{kind: :mcp, name: name}),
    do: gettext("Add the runner to \"{$name}\"", name: name)

  defp runner_title(%{name: name}), do: gettext("The new runner for \"{$name}\"", name: name)

  defp runner_sub(%{kind: :mcp}),
    do: gettext("With the runner, steps can run here when nobody is there.")

  defp runner_sub(%{version: nil}), do: gettext("It says no version now.")

  defp runner_sub(%{version: version}),
    do: gettext("It has the runner {$version} now.", version: version)

  defp runner_changes,
    do: [
      %{
        title: gettext("It signs in with a key or a local model on that machine"),
        note: gettext("A subscription login cannot be used by the runner."),
        tone: :warn
      },
      %{
        title: gettext("Work is pushed to it as signed tasks"),
        note: gettext("The runner calls out. Nothing is opened on its network."),
        tone: :info
      },
      %{
        title: gettext("The same rules apply"),
        note: gettext("Tools go through the hub, and only the server checks pass a task."),
        tone: :ok
      }
    ]
end
