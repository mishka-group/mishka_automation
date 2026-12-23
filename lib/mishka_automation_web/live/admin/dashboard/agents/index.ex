# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Agents.Index do
  @moduledoc """
  Coding agents (#40, design board Agents) at `/admin/dashboard/automation/agents`: where the
  agents of a site run, the tasks they do and the rules of the box they work in.

  The agents and the boxes are real: every one this installation has
  (`MishkaAutomation.Coding.Agent`, `MishkaAutomation.Coding.Box`). A part that is not built is pale
  with what it waits for (`MishkaAutomationWeb.Components.later/1`), and a site whose plugin is off
  sees that alone.

  Live: it follows `MishkaAutomation.Topics.coding/1`.

  ## Test ids

  `automation-agents-page`, `agents-off`, `agents-pair`, `agents-new-task`, `agents-later-mcp`,
  `agents-later-machines`, `agents-later-floor`, `agents-later-now`, `agents-later-rules`; the
  agents' own in `MishkaAutomationWeb.Coding.Parts`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.agents")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{Coding, Topics}
  alias MishkaAutomationWeb.Coding.Parts
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(:page_title, gettext("Coding agents"))
      |> assign(:on?, Coding.on?(socket.assigns.current_user.site_id))
      |> LivePage.follow(&Topics.coding/1)

    {:ok, new_socket}
  end

  @impl true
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
            icon="laptop"
            class="h-10!"
            disabled
            title={gettext("Machines cannot be paired yet.")}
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
        <Components.later
          icon="laptop"
          title={gettext("Where agents run")}
          text={
            gettext(
              "On the server through the runner, or on a developer's own machine, each with what it has open."
            )
          }
          why={gettext("Not built yet. It comes first.")}
          testid="agents-later-machines"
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
    </div>
    """
  end
end
