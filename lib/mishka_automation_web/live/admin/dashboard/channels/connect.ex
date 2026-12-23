# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Channels.Connect do
  @moduledoc """
  Where a site connects its account on a chat platform (#61, design board Connect) at
  `/admin/dashboard/automation/bots/channels/:platform/connect`, by the platform's key.

  What the platform hears and how it listens is real (`MishkaAutomation.Channels.Platform`). The
  steps themselves are not built yet: no key can be typed here, and the page says so. A platform
  that is not installed is not here; a master picks a site first, since an account is one site's.

  ## Test ids

  `automation-channel-connect-page`, `channel-later-steps`; the rest in
  `MishkaAutomationWeb.Channels.Parts`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission,
      MishkaAutomationWeb.SidebarMenu.permissions("automation.channel.connect")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomationWeb.Channels.Parts
  alias MishkaAutomationWeb.{Components, Routes}

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, assign(socket, :page_title, gettext("Connect a chat platform"))}

  @impl true
  def handle_params(%{"platform" => key}, _uri, socket) do
    case Parts.platform(key) do
      {_module, info} -> {:noreply, assign(socket, key: key, info: info)}
      nil -> {:noreply, assign(socket, key: key, info: nil)}
    end
  end

  @impl true
  def render(%{info: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-channel-connect-page">
      <Parts.not_here />
    </div>
    """
  end

  def render(assigns) do
    ~H"""
    <div
      class={["flex flex-col gap-4", Components.design_text()]}
      data-testid="automation-channel-connect-page"
    >
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <Components.page_head
        title={gettext("Connect {$name}", name: @info.label)}
        crumbs={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("Bots"), navigate: Routes.bots_path()},
          %{label: @info.label, navigate: Routes.channel_path(@key)},
          %{label: gettext("Connect")}
        ]}
      >
        <:sub>
          {gettext("A site connects its own bot account, and decides how much the bot hears.")}
        </:sub>
      </Components.page_head>

      <Parts.pick_site :if={@all_sites} />
      <div class="grid grid-cols-2 items-start gap-4 max-[980px]:grid-cols-1">
        <Components.later
          icon="link"
          title={gettext("The steps")}
          text={
            gettext(
              "What to do on the platform, where to type its key, and a check that a message arrives and is answered."
            )
          }
          why={gettext("Not built yet. No account can be connected today.")}
          testid="channel-later-steps"
        />
        <Parts.facts info={@info} />
      </div>
    </div>
    """
  end
end
