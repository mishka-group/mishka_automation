# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Channels do
  @moduledoc """
  The Chat channels part of the Settings page (#31): where bot teams listen and answer. The
  platforms are the ones installed plugins add on `"automation:channels"`
  (`MishkaAutomation.Settings.Channels.all/0`), read once when the part opens; each opens its
  plugin's page and says "Connected" once the site has the connection its account is, read again
  when the page hears the site's connections move (`{:settings_moved, kinds}`). With no
  channel plugin installed the part says so and names no platform. "Add a platform" opens a
  drawer that says a platform is one plugin on that event; "The bots" opens People and roles.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Settings.Channels
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Settings.{ConnectionCells, Frame}
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @missing "settings-channel-drawer"
  @event Channels.event()

  @impl true
  def mount(socket), do: {:ok, assign(socket, channels: nil, connections: %{})}

  @impl true
  def update(%{heard: {:settings_moved, kinds}}, %{assigns: %{channels: [_ | _]}} = socket) do
    case MapSet.member?(kinds, :connections) do
      true -> {:ok, fresh(socket)}
      false -> {:ok, socket}
    end
  end

  def update(%{heard: _message}, socket), do: {:ok, socket}

  def update(assigns, socket), do: {:ok, Frame.open(socket, assigns, :channels, &fresh/1)}

  defp fresh(socket) do
    channels = Channels.all()
    assign(socket, channels: channels, connections: connections(socket, channels))
  end

  defp connections(%{assigns: %{context: %{site_id: site_id}}}, channels)
       when is_binary(site_id) do
    case for(%{connection: name} <- channels, is_binary(name), do: name) do
      [] ->
        %{}

      names ->
        MishkaAutomation.Connection
        |> Ash.Query.filter(name in ^names)
        |> Ash.Query.select([:id, :name, :slug, :site_id])
        |> Ash.read!(tenant: site_id, authorize?: false, page: false)
        |> Map.new(&{to_string(&1.name), &1})
    end
  end

  defp connections(_socket, _channels), do: %{}

  @impl true
  def handle_event("missing", _params, socket) do
    send(self(), {:settings_window, :open, @missing, :drawer})
    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, missing: @missing, event: @event)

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
            phx-click="missing"
            phx-target={@myself}
            class="h-9! text-[12.5px]!"
            data-testid="settings-channels-connect"
          >
            {gettext("Add a platform")}
          </Components.action_button>
        </:tools>

        <div :if={@channels == []} class="mt-3">
          <Components.list_state
            status={:empty}
            title={gettext("No channel plugin is installed.")}
            text={
              gettext(
                "A chat platform is one plugin on the event {$event}: see the plugin guide.",
                event: @event
              )
            }
            testid="settings-channels-empty"
          />
        </div>

        <div :if={@channels != []} class="mt-3 flex flex-col gap-[7px]">
          <.link
            :for={channel <- @channels}
            navigate={channel_path(channel, @connections)}
            class="mk-card flex items-center gap-[11px] rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5 text-inherit no-underline"
            data-testid="settings-channel"
          >
            <Frame.tile tone={:b} icon={channel.icon} size={34} />
            <span class="min-w-0 flex-auto">
              <span class="block text-[13px] font-bold text-[#17161a]">{channel.label}</span>
              <span class="block text-[11.5px] font-medium text-[#6f6d68]">
                {channel.summary || ConnectionCells.kind_label(channel.connection_kind)}
              </span>
            </span>
            <span
              :if={channel.connection}
              class="text-[11.5px] font-medium text-[#6f6d68] max-sm:hidden"
            >
              {channel.connection}
            </span>
            <Frame.pill
              tone={(@connections[channel.connection] && :ok) || :mute}
              label={
                (@connections[channel.connection] && gettext("Connected")) ||
                  gettext("No account yet")
              }
              testid="settings-channel-state"
            />
            <span class="inline-flex text-[#a8a5a0]"><Components.glyph name="chevr" size={14} /></span>
          </.link>
        </div>

        <Frame.note>
          {gettext(
            "A platform is a plugin and its account is a connection. What each bot may hear and do is set on its platform page."
          )}
        </Frame.note>
      </Frame.part>

      <Windows.drawer
        id={@missing}
        title={gettext("Add a chat platform")}
        sub={gettext("A platform comes with its plugin")}
        icon="chat"
        tone={:mute}
        ui={UIAdapter}
      >
        <div class="flex flex-col gap-[18px]" data-testid="settings-channel-missing-drawer">
          <Components.drawer_section title={gettext("How a platform is added")}>
            <p class="m-0 text-[12.5px] leading-[1.6] font-medium text-[#3a382f]">
              {gettext(
                "A platform is one plugin that registers on the event {$event}. Install its plugin and it shows here; then add the connection its account signs in with.",
                event: @event
              )}
            </p>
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
