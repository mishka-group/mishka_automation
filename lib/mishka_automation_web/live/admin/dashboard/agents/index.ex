# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Agents.Index do
  @moduledoc """
  Coding agents (#40, design board Agents) at `/admin/dashboard/automation/agents`: where the
  agents of a site run, the tasks they do and the rules of the box they work in.

  Real: the machines, read off the first paint, searched (`?q=`) and paged (`?page=`), with
  "Pair a machine" (`MishkaAutomationWeb.Coding.Pairing`), and every agent this installation has
  (`MishkaAutomation.Coding.Agent`). A part that is not built is pale with what it waits for
  (`MishkaAutomationWeb.Components.later/1`), and a site whose plugin is off sees that alone.

  Live: it follows `MishkaAutomation.Topics.coding/1`, and reads the machines again once a minute,
  since one that stops calling says nothing (`MishkaAutomationWeb.Coding.Parts.look_again/1`).

  ## Test ids

  `automation-agents-page`, `agents-off`, `agents-pair`, `agents-new-task`, `agents-later-mcp`,
  `agents-later-floor`, `agents-later-now`, `agents-later-rules`; the agents' own in
  `MishkaAutomationWeb.Coding.Parts`, the machines' in `MishkaAutomationWeb.Coding.MachinesCard`
  and the pairing's in `MishkaAutomationWeb.Coding.Pairing`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.agents")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{Coding, CodingMachine, Topics}
  alias MishkaAutomation.Coding.Machines.PairForm
  alias MishkaAutomationWeb.Coding.{MachinesCard, Pairing, Parts}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, LivePage, Windows}
  alias MishkaGervaz.Toast

  @impl true
  def mount(_params, _session, socket) do
    user = AccessPermissions.with_permissions(socket.assigns.current_user)

    new_socket =
      socket
      |> assign(page_title: gettext("Coding agents"), current_user: user)
      |> assign(on?: Coding.on?(user.site_id), may_write?: Pairing.may_write?(user))
      |> assign(machines: nil, failed?: false, q: nil, number: 1, form_round: 0)
      |> Pairing.attach()
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Toast.attach()
      |> LivePage.follow(&Topics.coding/1)

    {:ok, new_socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    new_socket =
      socket
      |> assign(q: Helpers.search_text(params["q"]), number: number(params["page"]))
      |> read()

    {:noreply, new_socket}
  end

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
    fn -> {{q, number}, MachinesCard.read(user, q, number)} end
  end

  # What was read for another search or page is not shown: the read after it is on its way.
  @impl true
  def handle_async(:refresh, {:ok, {asked, page}}, socket) do
    new_socket =
      case asked == {socket.assigns.q, socket.assigns.number} do
        true -> assign(socket, machines: page, failed?: false)
        false -> socket
      end

    {:noreply, new_socket |> Parts.look_again() |> Refresh.refreshed(&task/1)}
  end

  def handle_async(:refresh, {:exit, _reason}, socket),
    do: {:noreply, socket |> assign(:failed?, true) |> Refresh.refreshed(&task/1)}

  @impl true
  def handle_event("coding_find", %{"q" => q}, socket),
    do: {:noreply, go(socket, q: Helpers.search_text(q))}

  def handle_event("coding_page", %{"page" => page}, socket),
    do: {:noreply, go(socket, q: socket.assigns.q, page: number(page))}

  def handle_event("coding_retry", _params, socket), do: {:noreply, read(socket)}

  def handle_event("coding_code", %{"id" => id}, %{assigns: %{may_write?: true}} = socket),
    do: {:noreply, new_code(socket, Helpers.uuid(id))}

  def handle_event(event, params, socket),
    do: {:noreply, Pairing.press(event, params, socket) || socket}

  defp go(socket, query) do
    query
    |> Enum.reject(fn {key, value} -> value in [nil, ""] or {key, value} == {:page, 1} end)
    |> Routes.agents_path()
    |> then(&push_patch(socket, to: &1, replace: true))
  end

  defp new_code(socket, nil), do: socket

  defp new_code(%{assigns: %{current_user: user}} = socket, id) do
    with {:ok, machine} <- CodingMachine.of(id, user),
         {:ok, machine} <- CodingMachine.change(machine, :new_code, %{}, user) do
      Pairing.show(socket, machine)
    else
      {:error, _error} ->
        Toast.push(socket, :warn, gettext("No new code was made. It may be paired by now."))
    end
  end

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &refresh/1)}

  def handle_info(:refresh_due, socket), do: {:noreply, Refresh.due(socket, &task/1)}
  def handle_info(:coding_look_again, socket), do: {:noreply, read(socket)}

  def handle_info({:form_saved, :create, %PairForm{machine: machine}}, socket),
    do: {:noreply, socket |> Pairing.made(machine) |> read()}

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
            variant={:primary}
            icon="plus"
            disabled
            title={gettext("Tasks cannot be made yet.")}
            data-testid="agents-new-task"
          >
            {gettext("New task")}
          </Components.action_button>
        </:actions>
      </Components.page_head>

      <Parts.off :if={!@on?} />

      <div :if={@on?} class="grid grid-cols-2 items-start gap-4 max-[980px]:grid-cols-1">
        <Components.later
          icon="plug"
          title={gettext("Your own agent pulls the work")}
          text={
            gettext(
              "One command connects your agent to this site, and the six tools it takes a task with."
            )
          }
          why={gettext("Not built yet. It comes with the tasks.")}
          testid="agents-later-mcp"
        />
        <MachinesCard.card
          page={@machines}
          failed?={@failed?}
          q={@q}
          user={@current_user}
          may_write?={@may_write?}
        />
        <Components.later
          icon="git"
          title={gettext("The factory floor")}
          text={
            gettext(
              "One card is one task on its own branch. A card moves right only when the step before it left proof."
            )
          }
          why={gettext("Not built yet. It comes with the tasks.")}
          testid="agents-later-floor"
        />
        <Components.later
          icon="code"
          title={gettext("Working now")}
          text={
            gettext("The sessions that are open on the runner and on paired machines, line by line.")
          }
          why={gettext("Not built yet. It comes with the runner.")}
          testid="agents-later-now"
        />
        <Components.later
          icon="shield"
          title={gettext("Workspace rules")}
          text={gettext("The sandbox of a new run, and the only names on the network it may reach.")}
          why={gettext("Not built yet. It comes with the server's checks.")}
          testid="agents-later-rules"
        />
      </div>

      <Parts.agents :if={@on?} />

      <Pairing.window pairing={@pairing} round={@form_round} user={@current_user} />
      <Pairing.drawer new_code={@new_code} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end
end
