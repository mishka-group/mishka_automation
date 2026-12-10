# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Channels do
  @moduledoc """
  The Chat channels part of the Settings page (#31): where bot teams listen and answer. Each
  platform opens its plugin's page, GitHub issues its connection's page, and a platform with no
  plugin yet ("X direct messages") opens a drawer that says what is missing. "The bots" opens
  People and roles, "Connect a platform" the plugin page of the shared channels plugin.

  Automation has no channels plugin yet, so the platforms are `MishkaAutomation.Settings.Sample`'s;
  a platform's connection is the site's real one when a connection of that name is there.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Settings.Sample
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @missing "settings-channel-drawer"

  @impl true
  def mount(socket), do: {:ok, assign(socket, connections: nil)}

  @impl true
  def update(%{heard: _message}, socket), do: {:ok, socket}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :part, :record, :context]))
      |> read()

    {:ok, new_socket}
  end

  defp read(%{assigns: %{connections: nil, context: %{site_id: site_id}}} = socket)
       when is_binary(site_id) do
    names = for %{connection: name} <- Sample.channels(), name != nil, do: name

    found =
      MishkaAutomation.Connection
      |> Ash.Query.filter(name in ^names)
      |> Ash.Query.select([:id, :name, :slug, :site_id])
      |> Ash.read!(tenant: site_id, authorize?: false, page: false)

    assign(socket, :connections, Map.new(found, &{to_string(&1.name), &1}))
  end

  defp read(%{assigns: %{connections: nil}} = socket), do: assign(socket, :connections, %{})
  defp read(socket), do: socket

  @impl true
  def handle_event("missing", _params, socket) do
    send(self(), {:settings_window, :open, @missing, :drawer})
    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, channels: Sample.channels(), missing: @missing)

    ~H"""
    <div id={@id}>
      <Frame.part
        title={gettext("Chat channels")}
        sub={
          gettext(
            "Where bot teams listen and answer. A mention alone never assigns work. Press a platform to open it."
          )
        }
        testid="settings-channels"
      >
        <:tools>
          <Components.action_button
            navigate={Routes.people_path()}
            data-testid="settings-channels-bots"
          >
            {gettext("The bots")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            icon="plus"
            navigate={Routes.plugin_path("mishka_automation_channels")}
            class="h-9! text-[12.5px]!"
            data-testid="settings-channels-connect"
          >
            {gettext("Connect a platform")}
          </Components.action_button>
        </:tools>

        <div class="mt-3 flex flex-col gap-[7px]">
          <%= for channel <- @channels do %>
            <.link
              :if={channel.installed?}
              navigate={channel_path(channel, @connections)}
              class="mk-card flex items-center gap-[11px] rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5 text-inherit no-underline"
              data-testid="settings-channel"
            >
              <Frame.tile tone={channel.tone} letter={channel.letter} size={34} />
              <span class="min-w-0 flex-auto">
                <span class="block text-[13px] font-bold text-[#17161a]">{channel.name}</span>
                <span class="block text-[11.5px] font-medium text-[#6f6d68]">{channel.sub}</span>
              </span>
              <span class="text-[11.5px] font-medium text-[#6f6d68] max-sm:hidden">{channel.hears}</span>
              <Frame.pill tone={:ok} label={gettext("Connected")} />
              <span class="inline-flex text-[#a8a5a0]"><Components.glyph name="chevr" size={14} /></span>
            </.link>
            <button
              :if={!channel.installed?}
              type="button"
              phx-click="missing"
              phx-target={@myself}
              class="mk-card flex w-full cursor-pointer items-center gap-[11px] rounded-xl border border-dashed border-[#dcdad3] bg-white px-3 py-2.5 text-left text-[#1b1a18]"
              data-testid="settings-channel-missing"
            >
              <Frame.tile tone={channel.tone} letter={channel.letter} size={34} />
              <span class="min-w-0 flex-auto">
                <span class="block text-[13px] font-bold text-[#17161a]">{channel.name}</span>
                <span class="block text-[11.5px] font-medium text-[#6f6d68]">{channel.sub}</span>
              </span>
              <Frame.pill tone={:mute} label={gettext("Not installed")} />
            </button>
          <% end %>
        </div>

        <Frame.note>
          {gettext(
            "A platform is a plugin and its account is a connection. What each bot may hear and do is set on its platform page."
          )}
        </Frame.note>
      </Frame.part>

      <Windows.drawer
        id={@missing}
        title={gettext("X direct messages")}
        sub={gettext("A chat platform that is not installed")}
        icon="chat"
        tone={:mute}
        chips={[{:mute, gettext("Not installed")}]}
        ui={UIAdapter}
      >
        <div class="flex flex-col gap-[18px]" data-testid="settings-channel-missing-drawer">
          <Components.drawer_section title={gettext("What is missing")}>
            <p class="m-0 text-[12.5px] leading-[1.6] font-medium text-[#3a382f]">
              {gettext(
                ~s(There is no channel plugin for X yet. A platform is one plugin that registers on the event automation:channels. When it is installed it shows here with a "Connect" button, like the others.)
              )}
            </p>
          </Components.drawer_section>
          <Components.drawer_section title={gettext("What exists today")}>
            <Components.drawer_list items={[
              %{title: "Telegram", note: gettext("A webhook with a secret header"), tone: :ok},
              %{title: "Slack", note: gettext("The Events API with a signature"), tone: :ok},
              %{title: "Discord", note: gettext("Commands and buttons over HTTPS"), tone: :ok}
            ]} />
          </Components.drawer_section>
        </div>
        <:actions>
          <Components.action_button phx-click={Windows.ask_close(@missing)}>
            {gettext("Close")}
          </Components.action_button>
          <Components.action_button variant={:primary} patch={Routes.settings_path("plugins")}>
            {gettext("Open the plugins")}
          </Components.action_button>
        </:actions>
      </Windows.drawer>
    </div>
    """
  end

  defp channel_path(%{plugin: plugin}, _connections) when is_binary(plugin),
    do: Routes.plugin_path(plugin)

  defp channel_path(%{connection: name}, connections) do
    case connections[name] do
      nil -> Routes.settings_path("connections")
      connection -> Routes.connection_path(connection)
    end
  end
end
