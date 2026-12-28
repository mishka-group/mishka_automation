# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.SiteServerTabs do
  @moduledoc """
  The hub's own tabs of one inside server (#66, design board Server): the CMS or an extension whose
  actions are tools. Each is a `:tab` part of `automation.hub.site_server`
  (`MishkaAutomation.Hooks.HubPage`) drawn with the server as `record`
  (`MishkaAutomation.Hub.Page.Facts.site_server/3`) and `%{actor:, site_id:, record:, numbers:}`
  as its context:

    * `overview/1`: what it is, and its calls of each hour;
    * `tools/1`: its tools (`MishkaAutomationWeb.Hub.ServerTools`);
    * `sign_ins/1`: that there is nothing to sign in to;
    * `calls/1`: the hub's calls of its tools (`MishkaAutomationWeb.Hub.CallsBlock`);
    * `safety/1`: how the hub keeps it safe.

  ## Test ids

  `hub-site-server-overview`, `hub-site-server-facts`, `hub-site-server-sign-ins`,
  `hub-server-tools`, `hub-server-calls`, `hub-server-kept-safe`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Hub.{CallsBlock, ServerCells, ServerTabs, ServerTools}
  alias MishkaCmsCore.Localized

  @doc "The Overview tab."
  def overview(assigns) do
    assigns = assign(assigns, :facts, facts(assigns.record))

    ~H"""
    <div class="grid grid-cols-12 items-start gap-4" data-testid="hub-site-server-overview">
      <Components.block
        title={gettext("What it is")}
        sub={
          gettext(
            "A part of this site. Its tools are the actions that the CMS and its plugins declare."
          )
        }
        span={7}
        testid="hub-site-server-facts"
      >
        <Components.facts rows={@facts} mono={[gettext("Application")]} />
      </Components.block>
      <ServerTabs.hours numbers={@context.numbers} sub={gettext("Each bar is one hour.")} />
    </div>
    """
  end

  defp facts(server) do
    [
      {gettext("Application"), (server.app && to_string(server.app)) || "—"},
      {gettext("Kind"), gettext("Inside, in the same process")},
      {gettext("How callers sign in"), gettext("with their own account of this site")},
      {gettext("Signed in"), gettext("everyone with an account")},
      {gettext("Tools an agent finds"), Localized.number(server.tools)},
      server.off > 0 && {gettext("Off on this site"), Localized.number(server.off)},
      server.person > 0 && {gettext("Kept for a person"), Localized.number(server.person)},
      server.dropped > 0 && {gettext("Left out"), ServerCells.dropped_text(server.dropped)},
      server.elsewhere != [] &&
        {gettext("Also in"), Enum.map_join(server.elsewhere, ", ", & &1.label)}
    ]
    |> Enum.filter(& &1)
  end

  @doc "The Tools tab: every tool of it the reader may see, the ones the site holds back too."
  def tools(assigns) do
    ~H"""
    <.live_component
      module={ServerTools}
      id="hub-server-tools"
      actor={@context.actor}
      site_id={@context.site_id}
      tools={@record.listed}
      off?={@record.health == :off}
      empty={gettext("The hub could not describe any of its tools to an agent.")}
    />
    """
  end

  @doc "The Sign-ins tab: an inside server has nothing to sign in to."
  def sign_ins(assigns) do
    ~H"""
    <Components.block title={gettext("Sign-ins")} testid="hub-site-server-sign-ins">
      <Components.list_state
        status={:empty}
        title={gettext("Nothing to sign in to")}
        text={
          gettext(
            "This server is a part of the site. Every caller uses their own CMS account, and a tool runs with the permissions of that account."
          )
        }
      />
    </Components.block>
    """
  end

  @doc "The Calls tab: the hub's calls of its tools."
  def calls(assigns) do
    assigns = assign(assigns, :keep, %{tools: assigns.record.names})

    ~H"""
    <.live_component
      module={CallsBlock}
      id="hub-server-calls"
      actor={@context.actor}
      keep={@keep}
    />
    """
  end

  @doc "The Safety tab."
  def safety(assigns) do
    ~H"""
    <div class="grid grid-cols-12 items-start gap-4">
      <ServerTabs.kept_safe inside />
      <Components.block
        title={gettext("Its limits")}
        sub={gettext("It has none of its own: nothing leaves the site.")}
        span={5}
        testid="hub-server-limits"
      >
        <p class="m-0 px-5 pb-4 text-[12.5px] font-medium leading-[1.6] text-[#3a382f]">
          {gettext(
            "The calls a minute of a key and the longest answer are the hub's, the same for every server inside. Each tool's own rule is changed in the Library."
          )}
        </p>
      </Components.block>
    </div>
    """
  end
end
