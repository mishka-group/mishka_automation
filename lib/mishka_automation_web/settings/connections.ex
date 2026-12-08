# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Connections do
  @moduledoc """
  The Connections part of the Settings page (#31): the named credentials of the site the page
  shows (`MishkaAutomation.Connection`), in their gervaz table (search, All / Needs a look /
  Paused), with "New connection" and, for a row, Open, both in one window holding the gervaz form
  (`MishkaAutomation.Resources.Fragments.ConnectionAdmin`). The edit window also removes the
  connection, after asking. One connection's own page (#72) is not built: Open is its place.

  A connection belongs to one site. On All sites a master sees every site's connections, each
  with its site, and picks the site of a new one in the form's Site field; reads and writes go
  through the master's actions (`:master_read`, `:master_create`, `:master_update`,
  `:master_destroy`), anyone else's through the site's own. The secret is never drawn: the table says "sealed ••••" and the form's secret field is empty, a new secret
  replacing the saved one.

  The page hands the part what it hears (`MishkaAutomationWeb.Settings.Parts`): the table's
  `{:row_action, "open_connection", …}`, the form's `{:form_saved, …}` and `{:form_cancelled, …}`.
  The connections' broadcasts reach the table through the page's gervaz forwarder
  (`MishkaGervaz.Table.Realtime.attach/1`), so a connection saved or removed in another tab shows
  at once. The part opens and closes its window through the page
  (`{:settings_window, :open | :close, id}`).
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Connection
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast

  @window "connection-window"
  @table "connections-table"

  @doc "The id of the part's window."
  @spec window() :: String.t()
  def window, do: @window

  @impl true
  def mount(socket), do: {:ok, assign(socket, editing: nil, round: 0)}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(assigns, socket),
    do: {:ok, assign(socket, Map.take(assigns, [:id, :part, :record, :context]))}

  defp heard(socket, {:row_action, "open_connection", payload}) do
    send(self(), {:settings_window, :open, @window})
    assign(socket, editing: row_id(payload), round: socket.assigns.round + 1)
  end

  defp heard(socket, {:form_saved, :create, %Connection{name: name}}) do
    Toast.send_toast(:ok, gettext(~s("%{name}" was saved.), name: to_string(name)))
    closed(socket)
  end

  defp heard(socket, {:form_saved, :update, %Connection{name: name}}) do
    Toast.send_toast(:ok, gettext(~s("%{name}" was saved.), name: to_string(name)))
    closed(socket)
  end

  defp heard(socket, {:form_cancelled, Connection}), do: closed(socket)

  defp heard(socket, :removed), do: closed(socket)
  defp heard(socket, _message), do: socket

  defp closed(socket) do
    send(self(), {:settings_window, :close, @window})
    assign(socket, editing: nil, round: socket.assigns.round + 1)
  end

  defp row_id(%{"id" => id}), do: id
  defp row_id(%{id: id}), do: id
  defp row_id(id) when is_binary(id), do: id

  @impl true
  def handle_event("new", _params, socket) do
    send(self(), {:settings_window, :open, @window})
    {:noreply, assign(socket, editing: nil, round: socket.assigns.round + 1)}
  end

  def handle_event("remove", _params, %{assigns: %{editing: id}} = socket) when is_binary(id) do
    %{context: context, id: part_id} = socket.assigns

    confirm = [
      title: gettext("Remove this connection?"),
      body:
        gettext(
          "Its secret is deleted. A step that names it fails with a plain sentence until it picks another one."
        ),
      tone: :danger,
      confirm_label: gettext("Remove it"),
      cancel_label: gettext("Keep it")
    ]

    remove = fn page_socket ->
      with {:ok, connection} <- fetch(context.actor, id),
           :ok <- remove(context.actor, connection) do
        send_update(__MODULE__, id: part_id, heard: :removed)

        Toast.push(
          page_socket,
          :ok,
          gettext(~s("%{name}" was removed.), name: to_string(connection.name))
        )
      else
        {:error, _refused} ->
          Toast.push(page_socket, :error, gettext("You may not remove this connection."))
      end
    end

    send(self(), {:settings_ask, confirm, remove})
    {:noreply, socket}
  end

  def handle_event("remove", _params, socket), do: {:noreply, socket}

  @doc """
  Reads the connection `id` for `actor`, its health loaded: a master on All sites through the
  master's action, anyone else in their own site.
  """
  @spec fetch(map(), String.t()) :: {:ok, Connection.t()} | {:error, term()}
  def fetch(%{site_id: nil} = actor, id),
    do: Ash.get(Connection, id, action: :master_get, actor: actor, load: [:health])

  def fetch(actor, id),
    do: MishkaAutomation.get_connection(id, actor: actor, tenant: actor.site_id, load: [:health])

  @doc "Changes `connection` with `params` (`paused`, say) as `actor`, as `fetch/2` reads it."
  @spec change(map(), Connection.t(), map()) :: {:ok, Connection.t()} | {:error, term()}
  def change(%{site_id: nil} = actor, connection, params),
    do: Ash.update(connection, params, action: :master_update, actor: actor, load: [:health])

  def change(actor, connection, params),
    do:
      MishkaAutomation.update_connection(connection, params,
        actor: actor,
        tenant: actor.site_id,
        load: [:health]
      )

  @doc "Removes `connection` as `actor`, as `fetch/2` reads it."
  @spec remove(map(), Connection.t()) :: :ok | {:error, term()}
  def remove(%{site_id: nil} = actor, connection),
    do: Ash.destroy(connection, action: :master_destroy, actor: actor)

  def remove(actor, connection),
    do: MishkaAutomation.destroy_connection(connection, actor: actor, tenant: actor.site_id)

  defp form_id(round), do: "connection-form-#{round}"

  @impl true
  def render(assigns) do
    assigns = assign(assigns, window: @window, table: @table, form_id: form_id(assigns.round))

    ~H"""
    <div id={@id}>
      <Components.card
        title={gettext("Connections")}
        icon="key"
        sub={
          gettext(
            "Named credentials, each of one site. A secret is sealed when it is saved and is never shown again."
          )
        }
        testid="settings-connections"
      >
        <:tools>
          <Components.action_button
            variant={:primary}
            phx-click="new"
            phx-target={@myself}
            data-testid="settings-connections-new"
          >
            {gettext("New connection")}
          </Components.action_button>
        </:tools>

        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={@table}
          resource={Connection}
          current_user={@context.actor}
          url_state={nil}
        />

        <p
          class="mt-3 mb-0 text-xs font-medium text-[#6f6d68]"
          data-testid="settings-connections-note"
        >
          {gettext(
            "A step receives a secret only while it runs. It is never written to a run row, a log or a page."
          )}
        </p>
      </Components.card>

      <UIAdapter.window
        id={@window}
        icon="key"
        title={(@editing && gettext("Change the connection")) || gettext("New connection")}
        sub={gettext("Steps use a connection by its name, never by its secret.")}
        request_close={Windows.ask_close(@window)}
        class="sm:w-[min(780px,calc(100vw-48px))]"
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={Connection}
          current_user={@context.actor}
          record_id={@editing}
          submit={:external}
          notify_dirty
        />
        <:footer>
          <p class="m-0 flex-[1_1_200px] text-[11.5px] leading-[1.45] font-semibold text-[#6f6d68]">
            {gettext("The secret is sealed when it is saved. You can replace it, not read it.")}
          </p>
          <span class="flex-auto"></span>
          <Components.action_button
            :if={@editing}
            variant={:secondary}
            phx-click="remove"
            phx-target={@myself}
            data-testid="connection-remove"
          >
            {gettext("Remove")}
          </Components.action_button>
          <Components.action_button
            variant={:secondary}
            phx-click={Windows.ask_close(@window)}
            data-testid="connection-cancel"
          >
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={@form_id <> "-form"}
            data-testid="connection-save"
          >
            {gettext("Save the connection")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>
    </div>
    """
  end
end
