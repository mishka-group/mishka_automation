# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Bots.Index do
  @moduledoc """
  Bots (#38, design board Bots) at `/admin/dashboard/automation/bots`: the bots of a site, their
  teams and the chat platforms people reach them on.

  The chat platforms are real: every one this installation has
  (`MishkaAutomation.Channels.Platform`), each a link to its page. The bots and the teams are not
  built yet, and their parts are pale with what they wait for
  (`MishkaAutomationWeb.Components.later/1`).

  Live: it follows `MishkaAutomation.Topics.bots/1`.

  ## Test ids

  `automation-bots-page`, `bots-new`, `bots-later-bots`, `bots-later-teams`; the platforms' own in
  `MishkaAutomationWeb.Channels.Parts`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.bots")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Topics
  alias MishkaAutomationWeb.Channels.Parts
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(:page_title, gettext("Bots"))
      |> LivePage.follow(&Topics.bots/1)

    {:ok, new_socket}
  end

  @impl true
  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="automation-bots-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <Components.page_head
        live_held={@live_held}
        title={gettext("Bots")}
        crumbs={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("Bots")}
        ]}
      >
        <:sub>
          {gettext(
            "A bot has one narrow job, its own limits and a person who answers for it. People reach it here and in a chat."
          )}
        </:sub>
        <:actions>
          <Components.action_button
            icon="bot"
            class="h-10!"
            disabled
            title={gettext("Bots cannot be made yet.")}
            data-testid="bots-new"
          >
            {gettext("New bot")}
          </Components.action_button>
        </:actions>
      </Components.page_head>

      <div class="grid grid-cols-2 items-start gap-4 max-[980px]:grid-cols-1">
        <Components.later
          icon="bot"
          title={gettext("Bots")}
          text={
            gettext(
              "Each bot with its job, its state, what woke it and what it spent. You talk to it here."
            )
          }
          why={gettext("Not built yet. It comes first.")}
          testid="bots-later-bots"
        />
        <Components.later
          icon="users"
          title={gettext("Teams")}
          text={
            gettext(
              "A few bots with one job, one mailbox, one budget and a lead, and what waits in the mailbox."
            )
          }
          why={gettext("Not built yet. It comes after the first bots.")}
          testid="bots-later-teams"
        />
      </div>

      <Parts.platforms />
    </div>
    """
  end
end
