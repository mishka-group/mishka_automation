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

  Under the platforms are the site's own channels (#191, `MishkaAutomation.Channel`), made
  without code, in their gervaz table (`MishkaAutomationWeb.Templates.ChannelRows`, each with the
  Custom chip; a master on All sites sees every site's, each with its site). "Add a channel"
  opens the gervaz form in a window (`MishkaAutomation.Resources.Fragments.ChannelAdmin`);
  pressing a row opens the same window on that channel (`edit`), with Remove, which asks first and
  is refused, with the workflows named, while a workflow sends through it. Under the form of a
  saved channel are "Test it", one message really sent, and "What it hears", the workflows its
  service calls, with "New workflow from this channel" (`MishkaAutomationWeb.Settings.ChannelWindow`);
  both are read when the window opens. The table follows its
  rows through the page's gervaz forwarder; the form's `{:form_saved, …}` and
  `{:form_cancelled, …}` close the window. Reads and writes go through the master's actions for
  a master, the site's own for anyone else.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Channel
  alias MishkaAutomation.Channel.Listening
  alias MishkaAutomation.Settings.{Channels, ChannelTestForm}
  alias MishkaAutomationWeb.Channels.Parts
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Settings.{ChannelWindow, ConnectionCells, Frame}
  alias MishkaAutomationWeb.Triggers.Words
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast

  @missing "settings-channel-drawer"
  @window "channel-window"
  @table "channels-table"
  @event Channels.event()

  @doc "The id of the part's channel window."
  @spec window() :: String.t()
  def window, do: @window

  @impl true
  def mount(socket),
    do:
      {:ok,
       assign(socket,
         channels: nil,
         connections: %{},
         round: 0,
         editing: nil,
         test: nil,
         hears: nil
       )}

  @impl true
  def update(%{heard: {:settings_moved, kinds}}, %{assigns: %{channels: [_ | _]}} = socket) do
    case MapSet.member?(kinds, :connections) do
      true -> {:ok, fresh(socket)}
      false -> {:ok, socket}
    end
  end

  def update(%{heard: {:form_saved, _mode, %Channel{name: name}}}, socket) do
    Toast.send_toast(:ok, gettext("\"{$name}\" was saved.", name: to_string(name)))
    {:ok, closed(socket)}
  end

  def update(%{heard: {:form_saved, :create, %ChannelTestForm{test: test}}}, socket),
    do: {:ok, assign(socket, :test, test)}

  def update(%{heard: {:form_cancelled, Channel}}, socket), do: {:ok, closed(socket)}

  def update(%{heard: _message}, socket), do: {:ok, socket}

  def update(assigns, socket), do: {:ok, Frame.open(socket, assigns, :channels, &fresh/1)}

  defp fresh(socket) do
    channels = socket.assigns.context.site_id |> Channels.all() |> Enum.reject(& &1.custom)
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

  defp closed(socket) do
    send(self(), {:settings_window, :close, @window})
    assign(socket, round: socket.assigns.round + 1, editing: nil)
  end

  @impl true
  def handle_event("missing", _params, socket) do
    send(self(), {:settings_window, :open, @missing, :drawer})
    {:noreply, socket}
  end

  def handle_event("new", _params, socket) do
    send(self(), {:settings_window, :open, @window})
    {:noreply, assign(socket, round: socket.assigns.round + 1, editing: nil)}
  end

  def handle_event("edit", %{"id" => id}, socket) do
    new_socket =
      case fetch(socket.assigns.context.actor, id) do
        {:ok, channel} ->
          send(self(), {:settings_window, :open, @window})

          assign(socket,
            round: socket.assigns.round + 1,
            editing: channel,
            test: nil,
            hears: hears(channel, socket.assigns.context.actor)
          )

        {:error, _not_here} ->
          socket
      end

    {:noreply, new_socket}
  end

  def handle_event("listen", _params, %{assigns: %{hears: %{project_id: id}}} = socket)
      when is_binary(id) do
    new_socket =
      case Listening.start(socket.assigns.editing, id, socket.assigns.context.actor) do
        {:ok, workflow} ->
          Routes.open_editor(socket, workflow.id)

        {:error, error} ->
          Toast.send_toast(
            :error,
            MishkaGervaz.Errors.extract_error_message(error, MishkaAutomation.Workflow)
          )

          socket
      end

    {:noreply, new_socket}
  end

  def handle_event("listen", _params, socket), do: {:noreply, socket}

  def handle_event("remove", _params, %{assigns: %{editing: %Channel{} = channel}} = socket) do
    actor = socket.assigns.context.actor
    part = socket.assigns.id

    confirm = [
      title: gettext("Remove \"{$name}\"?", name: to_string(channel.name)),
      body:
        gettext(
          "Its connection stays. A workflow that sends through it must be changed first, so nothing stops by surprise. This cannot be taken back."
        ),
      tone: :danger,
      confirm_label: gettext("Remove it"),
      cancel_label: gettext("Cancel")
    ]

    remove = fn page_socket ->
      case remove(actor, channel) do
        :ok ->
          send_update(__MODULE__, id: part, heard: {:form_cancelled, Channel})

          Toast.push(
            page_socket,
            :ok,
            gettext("\"{$name}\" was removed.", name: to_string(channel.name))
          )

        {:error, error} ->
          Toast.push(page_socket, :error, refusal(error))
      end
    end

    send(self(), {:settings_ask, confirm, remove})
    {:noreply, socket}
  end

  def handle_event("remove", _params, socket), do: {:noreply, socket}

  defp hears(channel, actor),
    do: %{
      heard: Listening.of(channel, actor),
      project_id: Listening.project(channel, actor),
      host: Words.host(channel.site_id)
    }

  @doc """
  Reads the channel `id` for `actor`: a master through the master's read, anyone else in their
  own site, so a site user never opens another site's channel, whatever the id.
  """
  @spec fetch(map(), String.t()) :: {:ok, Channel.t()} | {:error, term()}
  def fetch(%{site_id: nil} = actor, id),
    do: Ash.get(Channel, id, action: :master_get, actor: actor)

  def fetch(actor, id), do: Ash.get(Channel, id, actor: actor, tenant: actor.site_id)

  @doc "Removes `channel` as `actor`, as `fetch/2` reads it; refused while a workflow sends through it."
  @spec remove(map(), Channel.t()) :: :ok | {:error, term()}
  def remove(%{site_id: nil} = actor, channel),
    do: channel |> Ash.Changeset.for_destroy(:master_destroy, %{}, actor: actor) |> Ash.destroy()

  def remove(actor, channel),
    do: MishkaAutomation.destroy_channel(channel, actor: actor, tenant: actor.site_id)

  defp refusal(%Ash.Error.Invalid{errors: [%{message: message} = error | _]})
       when is_binary(message),
       do: MishkaGervaz.Errors.extract_error_message(error)

  defp refusal(_error), do: gettext("You may not remove this channel.")

  defp form_id(round), do: "channel-form-#{round}"

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        missing: @missing,
        event: @event,
        window: @window,
        table: @table,
        form_id: form_id(assigns.round)
      )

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
            phx-click="missing"
            phx-target={@myself}
            data-testid="settings-channels-connect"
          >
            {gettext("Add a platform")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            icon="plus"
            phx-click="new"
            phx-target={@myself}
            class="h-9! text-[12.5px]!"
            data-testid="settings-channels-new"
          >
            {gettext("Add a channel")}
          </Components.action_button>
        </:tools>

        <div :if={@channels == []} class="mt-3">
          <Components.list_state
            status={:empty}
            title={gettext("No plugin brings a chat platform yet.")}
            text={
              gettext(
                "The channels of your own, below, work without one. A platform comes with its plugin."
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
              tone={tone(channel, @connections)}
              label={state(channel, @connections)}
              testid="settings-channel-state"
            />
            <span class="inline-flex text-[#a8a5a0]"><Components.glyph name="chevr" size={14} /></span>
          </.link>
        </div>

        <div class="mt-5" data-testid="settings-custom-channels">
          <h3 class={["m-0 mb-1 text-[13px] font-bold text-[#17161a]", Components.space_font()]}>
            {gettext("Channels of your own")}
          </h3>
          <p class="m-0 mb-2.5 text-[11.5px] font-medium text-[#6f6d68]">
            {gettext(
              "A connection of this site, a path and a body: a Send a message step sends through it. Rooms, buttons, files and bots need a platform plugin."
            )}
          </p>
          <.live_component
            module={MishkaGervaz.Table.Web.Live}
            id={@table}
            resource={Channel}
            current_user={@context.actor}
            url_state={nil}
          />
        </div>

        <Frame.note>
          {gettext(
            "A platform is a plugin, and a site connects its own account to it. What each bot may hear and do is set on its platform page."
          )}
        </Frame.note>
      </Frame.part>

      <UIAdapter.window
        id={@window}
        icon="chat"
        title={(@editing && gettext("Change the channel")) || gettext("Add a channel")}
        sub={
          gettext(
            "A message goes to the connection's address and this path, signed by the connection."
          )
        }
        request_close={Windows.ask_close(@window)}
        class="sm:w-[min(720px,calc(100vw-48px))]"
      >
        <.live_component
          :if={@editing}
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={Channel}
          current_user={@context.actor}
          record_id={@editing.id}
          submit={:external}
          notify_dirty
        />
        <ChannelWindow.trial
          :if={@editing}
          id={@form_id <> "-test"}
          channel={@editing}
          actor={@context.actor}
          test={@test}
        />
        <ChannelWindow.hears
          :if={@editing}
          heard={@hears.heard}
          may?={is_binary(@hears.project_id)}
          host={@hears.host}
          target={@myself}
        />
        <.live_component
          :if={!@editing}
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={Channel}
          current_user={@context.actor}
          submit={:external}
          notify_dirty
        />
        <:footer>
          <Components.action_button
            :if={@editing}
            variant={:danger}
            phx-click="remove"
            phx-target={@myself}
            data-testid="channel-remove"
          >
            {gettext("Remove")}
          </Components.action_button>
          <span class="flex-auto"></span>
          <Components.action_button
            variant={:secondary}
            phx-click={Windows.ask_close(@window)}
            data-testid="channel-cancel"
          >
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={@form_id <> "-form"}
            data-testid="channel-save"
          >
            {gettext("Save the channel")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>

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
                "A platform comes with its plugin. Install the plugin and it shows here; then add the connection its account signs in with."
              )}
            </p>
            <p class="m-0 mt-2 text-[11.5px] leading-[1.6] font-medium text-[#6f6d68]">
              {gettext("For developers: a platform is one plugin on the event {$event}.",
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

  defp tone(%{account: nil, connection: name}, connections),
    do: if(connections[name], do: :ok, else: :mute)

  defp tone(%{account: :connected}, _connections), do: :ok
  defp tone(%{account: :paused}, _connections), do: :warn
  defp tone(%{account: :failing}, _connections), do: :bad

  defp state(%{account: nil, connection: name}, connections),
    do: if(connections[name], do: gettext("Connected"), else: gettext("No account yet"))

  defp state(%{account: state}, _connections), do: Parts.state(state)

  defp channel_path(%{page: page}, _connections) when is_binary(page), do: page

  defp channel_path(%{plugin: plugin}, _connections) when is_binary(plugin),
    do: Routes.plugin_path(plugin)

  defp channel_path(%{connection: name}, connections) do
    case connections[name] do
      nil -> Routes.settings_path("connections")
      connection -> Routes.connection_path(connection)
    end
  end
end
