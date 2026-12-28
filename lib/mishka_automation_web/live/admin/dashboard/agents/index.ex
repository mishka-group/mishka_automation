# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Agents.Index do
  @moduledoc """
  Coding agents (#40, design board Agents) at `/admin/dashboard/automation/agents`: where the
  agents of a site run, the tasks they do and the rules of the box they work in.

  `MishkaAutomation.Coding.Floor` reads the tasks and what the agents ask, off the first paint and
  with the machines, which are searched (`?q=`) and paged (`?page=`). The floor's repository
  (`?repo=`) and "Mine" (`?mine=1`) narrow what was read. "Pair a machine" and "New task" open their
  windows (`MishkaAutomationWeb.Coding.Pairing`, `MishkaAutomationWeb.Coding.NewTask`). A part that
  is not built is pale with what it waits for (`MishkaAutomationWeb.Components.later/1`), and a site
  whose plugin is off sees that alone.

  Live: it follows `MishkaAutomation.Topics.coding/1` and the keys of the hub, and reads again once a
  minute, since a machine that stops calling says nothing (`MishkaAutomationWeb.Coding.Parts.look_again/1`).

  ## Test ids

  `automation-agents-page`, `agents-off`, `agents-pair`, `agents-new-task`; each card names its own in
  its module.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.agents")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{Coding, CodingMachine, Topics}
  alias MishkaAutomation.Coding.Dispatch.Ready
  alias MishkaAutomation.Coding.{Factory, Floor}
  alias MishkaAutomation.Coding.Machines.PairForm
  alias MishkaAutomation.Coding.Tasks.TaskForm
  alias MishkaAutomation.Coding.Workspace.HostForm

  alias MishkaAutomationWeb.Coding.{
    AsksCard,
    FactoryCard,
    FloorCard,
    MachinesCard,
    NewTask,
    NowCard
  }

  alias MishkaAutomationWeb.Coding.{Pairing, Parts, PullCard, WaysCard, WorkspaceCard}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Evals.Pill
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, Windows}
  alias MishkaGervaz.Toast

  @impl true
  def mount(_params, _session, socket) do
    user = AccessPermissions.with_permissions(socket.assigns.current_user)

    new_socket =
      socket
      |> assign(page_title: gettext("Coding agents"), current_user: user)
      |> assign(on?: Coding.on?(user.site_id), may_write?: Pairing.may_write?(user))
      |> assign(
        machines: nil,
        floor: nil,
        rules: nil,
        factory: nil,
        runner: nil,
        failed?: false,
        form_round: 0
      )
      |> assign(q: nil, number: 1, repository: nil, mine?: false, shown: %{}, now: nil, fresh: [])
      |> Pairing.attach()
      |> NewTask.attach()
      |> PullCard.attach()
      |> WorkspaceCard.attach()
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Leave.attach(params: [])
      |> Toast.attach()
      |> LivePage.follow(&(Topics.coding(&1) ++ Topics.hub_clients(&1)))

    {:ok, new_socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    params = Helpers.address(params, ~w(q page repo mine))
    asked = {machine_text(params["q"]), number(params["page"])}
    read? = is_nil(socket.assigns.machines) or asked != asked(socket.assigns)

    new_socket =
      socket
      |> assign(q: elem(asked, 0), number: elem(asked, 1))
      |> assign(repository: Helpers.search_text(params["repo"]), mine?: params["mine"] == "1")
      |> then(&if(read?, do: read(&1), else: &1))

    {:noreply, new_socket}
  end

  defp asked(%{q: q, number: number}), do: {q, number}

  # No machine's name is longer.
  defp machine_text(text),
    do: text |> Helpers.search_text() |> then(&(&1 && String.slice(&1, 0, 40)))

  defp number(text) do
    case Integer.parse(text || "") do
      {number, ""} when number in 1..100_000 -> number
      _none -> 1
    end
  end

  defp read(%{assigns: %{on?: false}} = socket), do: socket
  defp read(socket), do: Refresh.refresh(socket, &task/1, now: true)

  defp refresh(socket), do: Refresh.refresh(socket, &task/1)

  defp task(%{assigns: %{current_user: user, q: q, number: number}}) do
    fn ->
      {{q, number}, MachinesCard.read(user, q, number), Floor.read(user),
       WorkspaceCard.read(user), Factory.read(user), Ready.kinds(user.site_id).runner}
    end
  end

  # Machines that were read for another search or page are not shown: the read after it is on its way.
  @impl true
  def handle_async(:refresh, {:ok, {asked, page, floor, rules, factory, runner}}, socket) do
    machines = if(asked == asked(socket.assigns), do: page, else: socket.assigns.machines)

    new_socket =
      socket
      |> assign(machines: machines, floor: floor, rules: rules, factory: factory)
      |> assign(runner: runner, failed?: false)
      |> assign(:fresh, FloorCard.fresh(socket.assigns.floor, floor))
      |> Parts.look_again()
      |> Refresh.refreshed(&task/1)

    {:noreply, new_socket}
  end

  def handle_async(:refresh, {:exit, _reason}, socket),
    do: {:noreply, socket |> assign(:failed?, true) |> Refresh.refreshed(&task/1)}

  @impl true
  def handle_event("coding_find", %{"q" => q}, socket),
    do: {:noreply, go(socket, q: machine_text(q), page: 1)}

  def handle_event("coding_page", %{"page" => page}, socket),
    do: {:noreply, go(socket, page: number(page))}

  def handle_event("floor_repository", %{"option" => "all"}, socket),
    do: {:noreply, go(socket, repo: nil)}

  def handle_event("floor_repository", %{"option" => name}, socket),
    do: {:noreply, go(socket, repo: name)}

  def handle_event("floor_mine", _params, socket),
    do: {:noreply, go(socket, mine: !socket.assigns.mine?)}

  def handle_event("floor_all", _params, socket),
    do: {:noreply, go(socket, repo: nil, mine: false)}

  def handle_event("floor_more", %{"column" => column}, socket),
    do: {:noreply, update(socket, :shown, &FloorCard.more(&1, column))}

  def handle_event("floor_fewer", %{"column" => column}, socket),
    do: {:noreply, update(socket, :shown, &Map.delete(&1, column))}

  def handle_event("now_pick", %{"id" => id}, socket), do: {:noreply, assign(socket, :now, id)}

  def handle_event("coding_retry", _params, socket), do: {:noreply, read(socket)}

  def handle_event("coding_code", %{"id" => id}, %{assigns: %{may_write?: true}} = socket),
    do: {:noreply, ask_code(socket, Helpers.uuid(id))}

  def handle_event(event, params, socket) do
    new_socket =
      Enum.find_value([Pairing, NewTask, PullCard, AsksCard, WorkspaceCard], socket, fn part ->
        part.press(event, params, socket)
      end)

    {:noreply, new_socket}
  end

  # The address keeps what narrows the page; a page that is the first, or a filter that is off, is
  # left out.
  defp go(%{assigns: assigns} = socket, changed) do
    [q: assigns.q, page: assigns.number, repo: assigns.repository, mine: assigns.mine?]
    |> Keyword.merge(changed)
    |> Enum.flat_map(fn
      {_key, value} when value in [nil, "", false] -> []
      {:page, 1} -> []
      {:mine, true} -> [mine: 1]
      kept -> [kept]
    end)
    |> Routes.agents_path()
    |> then(&push_patch(socket, to: &1, replace: true))
  end

  # The last code of the machine ended before it was used.
  defp ask_code(socket, nil), do: socket

  defp ask_code(%{assigns: %{current_user: user}} = socket, id) do
    case CodingMachine.of(id, user) do
      {:ok, machine} ->
        confirm = [
          title: gettext("Make a new code for \"{$name}\"?", name: machine.name),
          body:
            gettext(
              "Its last code ended before it was used. The new one is shown once, works once and ends in 10 minutes."
            ),
          confirm_label: gettext("Make a new code")
        ]

        Ask.ask(socket, confirm, machine, &new_code(&1, id))

      {:error, _error} ->
        not_paired_any_more(socket)
    end
  end

  defp new_code(%{assigns: %{current_user: user}} = socket, id) do
    with {:ok, machine} <- CodingMachine.of(id, user),
         {:ok, machine} <- CodingMachine.change(machine, :new_code, %{}, user) do
      Pairing.show(socket, machine)
    else
      {:error, _error} -> not_paired_any_more(socket)
    end
  end

  defp not_paired_any_more(socket),
    do: Toast.push(socket, :warn, gettext("No new code was made. It may be paired by now."))

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket),
    do:
      {:noreply, socket |> Pairing.heard(message) |> LivePage.heard_row(message, %{}, &refresh/1)}

  def handle_info(:refresh_due, socket), do: {:noreply, Refresh.due(socket, &task/1)}
  def handle_info(:coding_look_again, socket), do: {:noreply, read(socket)}

  def handle_info({:form_saved, :create, %PairForm{machine: machine}}, socket),
    do: {:noreply, socket |> Pairing.made(machine) |> read()}

  def handle_info({:form_saved, :create, %TaskForm{} = saved}, socket),
    do: {:noreply, socket |> NewTask.made(saved) |> read()}

  def handle_info({:site_picked, TaskForm, site_id}, socket),
    do: {:noreply, NewTask.on_site(socket, site_id)}

  def handle_info({:form_saved, :create, %HostForm{host: host}}, socket),
    do: {:noreply, WorkspaceCard.added(socket, host)}

  def handle_info({:toast_undo, {:coding_host_back, host}}, socket),
    do: {:noreply, WorkspaceCard.back(socket, host)}

  def handle_info({:form_cancelled, HostForm}, socket),
    do: {:noreply, WorkspaceCard.closed(socket)}

  def handle_info({:form_cancelled, TaskForm}, socket), do: {:noreply, NewTask.cancelled(socket)}

  def handle_info({:form_cancelled, PairForm}, socket), do: {:noreply, Pairing.cancelled(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <div
      class={["flex flex-col gap-4", Components.design_text()]}
      data-testid="automation-agents-page"
    >
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <Components.page_head
        live_held={@live_held}
        title={gettext("Coding agents")}
        crumbs={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("Coding agents")}
        ]}
      >
        <:sub>
          {gettext(
            "Claude Code, Codex and OpenCode take work from here. They reproduce first, make the smallest fix, and only the server's checks can pass a task."
          )}
        </:sub>
        <:actions :if={@on?}>
          <.live_component module={Pill} id="agents-evals" user={@current_user} view={:parts} />
          <Components.action_button
            :if={@may_write?}
            icon="laptop"
            class="h-10!"
            phx-click="coding_pair"
            data-testid="agents-pair"
          >
            {gettext("Pair a machine")}
          </Components.action_button>
          <Components.action_button
            :if={@may_write?}
            variant={:primary}
            icon="plus"
            phx-click="task_new"
            data-testid="agents-new-task"
          >
            {gettext("New task")}
          </Components.action_button>
        </:actions>
      </Components.page_head>

      <Parts.off :if={!@on?} />

      <div
        :if={@on?}
        class="grid grid-cols-[minmax(0,1.2fr)_minmax(0,1fr)] items-stretch gap-4 max-[980px]:grid-cols-1"
      >
        <PullCard.card floor={@floor} command={@command} />
        <MachinesCard.card
          page={@machines}
          failed?={@failed?}
          q={@q}
          user={@current_user}
          may_write?={@may_write?}
        />
      </div>

      <WaysCard.card :if={@on?} command={@command} runner={@runner} />

      <FloorCard.card
        :if={@on? and (@floor || !@failed?)}
        floor={@floor}
        repository={@repository}
        mine?={@mine?}
        shown={@shown}
        fresh={@fresh}
        user={@current_user}
      />

      <div
        :if={@on? and (@floor || !@failed?)}
        class="grid grid-cols-[minmax(0,1.5fr)_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1"
      >
        <NowCard.card floor={@floor} picked={@now} />
        <div class="flex min-w-0 flex-col gap-4">
          <AsksCard.card :if={@floor} asks={@floor.asks} />
          <WorkspaceCard.card rules={@rules} user={@current_user} />
        </div>
      </div>

      <FactoryCard.card :if={@on?} cards={@factory} />

      <Parts.agents :if={@on?} />

      <Pairing.window pairing={@pairing} round={@form_round} user={@current_user} />
      <Pairing.drawer new_code={@new_code} />
      <NewTask.window tasking={@tasking} round={@form_round} user={@current_user} />
      <PullCard.drawer verb={@verb} />
      <WorkspaceCard.window hosting?={@hosting?} round={@form_round} user={@current_user} />
      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end
end
