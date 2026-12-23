# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Channels.Show do
  @moduledoc """
  One chat platform of a site (#60, design board Channel) at
  `/admin/dashboard/automation/bots/channels/:platform`, by the platform's key.

  What the platform hears is real (`MishkaAutomation.Channels.Platform`). A site cannot connect an
  account yet, so the page says that none is connected, and the rooms, the people and the log are
  pale with what they wait for. A platform that is not installed is not here; a master picks a site
  first, since an account is one site's.

  Live: it follows `MishkaAutomation.Topics.bots/1`.

  ## Test ids

  `automation-channel-page`, `channel-connect`, `channel-later-rooms`, `channel-later-log`; the rest
  in `MishkaAutomationWeb.Channels.Parts`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.channel")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Topics
  alias MishkaAutomationWeb.Channels.Parts
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @impl true
  def mount(_params, _session, %{assigns: %{current_user: user}} = socket) do
    writes = SidebarMenu.permissions("automation.channel.connect")

    new_socket =
      socket
      |> assign(:may_connect?, AccessPermissions.match?(user, %{}, permissions: writes))
      |> LivePage.follow(&Topics.bots/1)

    {:ok, new_socket}
  end

  @impl true
  def handle_params(%{"platform" => key}, _uri, socket) do
    {title, found} = named(Parts.platform(key))
    {:noreply, assign(socket, key: key, info: found, page_title: title)}
  end

  defp named({_module, info}), do: {info.label, info}
  defp named(nil), do: {gettext("Chat platform"), nil}

  @impl true
  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def render(%{info: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-channel-page">
      <Parts.not_here />
    </div>
    """
  end

  def render(assigns) do
    ~H"""
    <div
      class={["flex flex-col gap-4", Components.design_text()]}
      data-testid="automation-channel-page"
    >
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <Components.page_head
        live_held={@live_held}
        title={@info.label}
        crumbs={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("Bots"), navigate: Routes.bots_path()},
          %{label: @info.label}
        ]}
      >
        <:sub>
          {gettext(
            "A site's own account on this platform: its rooms, the people who linked theirs, and what was said."
          )}
        </:sub>
      </Components.page_head>

      <Parts.pick_site :if={@all_sites} />
      <Components.card :if={!@all_sites} body_class="p-0">
        <Components.list_state
          status={:empty}
          title={gettext("No account is connected")}
          text={
            gettext("Nothing is heard from {$name} and nothing is sent there.", name: @info.label)
          }
          testid="channel-none"
        >
          <:action>
            <Components.action_button
              :if={@may_connect?}
              navigate={Routes.channel_connect_path(@key)}
              icon="link"
              data-testid="channel-connect"
            >
              {gettext("What connecting takes")}
            </Components.action_button>
          </:action>
        </Components.list_state>
      </Components.card>

      <div class="grid grid-cols-2 items-start gap-4 max-[980px]:grid-cols-1">
        <Parts.facts info={@info} />
        <div class="flex flex-col gap-4">
          <Components.later
            icon="hash"
            title={gettext("Rooms and people")}
            text={
              gettext(
                "The rooms the account is in, who answers there, and the people who linked their own account."
              )
            }
            why={gettext("Not built yet. It comes with the first account.")}
            testid="channel-later-rooms"
          />
          <Components.later
            icon="history"
            title={gettext("The log")}
            text={gettext("What was heard, what was sent, and what did not arrive, with why.")}
            why={gettext("Not built yet. It comes with the first account.")}
            testid="channel-later-log"
          />
        </div>
      </div>
    </div>
    """
  end
end
