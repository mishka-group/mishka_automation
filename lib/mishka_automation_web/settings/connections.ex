# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Connections do
  @moduledoc """
  The Connections part of the Settings page (#31): the named credentials of the site the page
  shows (`MishkaAutomation.Connection`), in their gervaz table drawn as the design's rows
  (`MishkaAutomationWeb.Templates.ConnectionRows`: search, All / Needs a look / Paused), and
  "New connection", whose window holds the gervaz form
  (`MishkaAutomation.Resources.Fragments.ConnectionAdmin`). A row opens the connection's own page
  (`MishkaAutomationWeb.Live.Admin.Dashboard.Automation.Settings.Connection`), where it is
  changed, paused and removed; `open/3`, `fetch/2`, `change/3`, `remove/3` and `history/2` are
  how that page reads and writes it.

  A connection belongs to one site. On All sites a master sees every site's connections, each
  with its site, and picks the site of a new one in the form's Site field; reads and writes go
  through the master's actions (`:master_read`, `:master_create`, `:master_update`,
  `:master_destroy`), anyone else's through the site's own. The secret is never drawn: the table
  says "sealed ••••" and the form's secret field is empty.

  The page hands the part what it hears (`MishkaAutomationWeb.Settings.Parts`): the form's
  `{:form_saved, …}` and `{:form_cancelled, …}`. The connections' broadcasts reach the table
  through the page's gervaz forwarder (`MishkaGervaz.Table.Realtime.attach/1`), so a connection
  saved or removed in another tab shows at once. The part opens and closes its window through the
  page (`{:settings_window, :open | :close, id}`).
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Connection
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast

  @window "connection-window"
  @table "connections-table"
  @history 20

  @doc "The id of the part's window."
  @spec window() :: String.t()
  def window, do: @window

  @impl true
  def mount(socket), do: {:ok, assign(socket, round: 0)}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(assigns, socket),
    do: {:ok, assign(socket, Map.take(assigns, [:id, :part, :record, :context]))}

  defp heard(socket, {:form_saved, :create, %Connection{name: name}}) do
    Toast.send_toast(:ok, gettext(~s("%{name}" was saved.), name: to_string(name)))
    closed(socket)
  end

  defp heard(socket, {:form_cancelled, Connection}), do: closed(socket)
  defp heard(socket, _message), do: socket

  defp closed(socket) do
    send(self(), {:settings_window, :close, @window})
    assign(socket, round: socket.assigns.round + 1)
  end

  @impl true
  def handle_event("new", _params, socket) do
    send(self(), {:settings_window, :open, @window})
    {:noreply, assign(socket, round: socket.assigns.round + 1)}
  end

  @doc """
  Reads the connection `id` for `actor`, its health loaded: a master on All sites through the
  master's action, anyone else in their own site.
  """
  @spec fetch(map(), String.t()) :: {:ok, Connection.t()} | {:error, term()}
  def fetch(%{site_id: nil} = actor, id),
    do: Ash.get(Connection, id, action: :master_get, actor: actor, load: [:health])

  def fetch(actor, id),
    do: MishkaAutomation.get_connection(id, actor: actor, tenant: actor.site_id, load: [:health])

  @doc """
  Reads the connection a page's address names for `actor` (`MishkaAutomationWeb.Routes.connection_path/2`),
  its health loaded:

    * by its slug, in the actor's own site; a master on All sites reads it in `site_id`, the site
      the link names, or in the one site that holds it when the link names none (two sites with
      the slug and no site named find nothing);
    * an address that holds its id (an older link) answers `{:moved, connection}`, so the page goes
      to its slug.

  One query for a slug, a second only for an address that is an id. A site user never reads
  another site's connection, whatever the address says.
  """
  @spec open(map(), String.t(), String.t() | nil) ::
          {:ok, Connection.t()} | {:moved, Connection.t()} | {:error, term()}
  def open(actor, key, site_id) do
    case by_slug(actor, key, site_id) do
      {:ok, connection} -> {:ok, connection}
      {:error, _not_here} = not_here -> by_id(actor, Helpers.uuid(key), not_here)
    end
  end

  defp by_slug(%{site_id: nil} = actor, slug, site_id) do
    Connection
    |> Ash.Query.for_read(:master_by_slug, %{slug: slug, site_id: site_id}, actor: actor)
    |> Ash.Query.load(:health)
    |> Ash.read()
    |> case do
      {:ok, [connection]} -> {:ok, connection}
      {:ok, _none_or_many} -> {:error, :not_found}
      {:error, error} -> {:error, error}
    end
  end

  defp by_slug(actor, slug, _site_id),
    do:
      MishkaAutomation.get_connection_by_slug(slug,
        actor: actor,
        tenant: actor.site_id,
        load: [:health]
      )

  defp by_id(_actor, nil, not_here), do: not_here

  defp by_id(actor, id, not_here) do
    case fetch(actor, id) do
      {:ok, connection} -> {:moved, connection}
      {:error, _gone} -> not_here
    end
  end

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

  @doc """
  Runs the update `action` with nothing to give (`:remind_me`, `:forget_reminder`) on
  `connection` as `actor`, as `fetch/2` reads it: its `:master_` twin for a master on All sites.
  """
  @spec act(map(), Connection.t(), atom()) :: {:ok, Connection.t()} | {:error, term()}
  def act(%{site_id: nil} = actor, connection, action),
    do:
      Ash.update(connection, %{},
        action: MishkaAutomation.Scope.action(actor, action),
        actor: actor,
        load: [:health]
      )

  def act(actor, connection, action),
    do:
      Ash.update(connection, %{},
        action: action,
        actor: actor,
        tenant: actor.site_id,
        load: [:health]
      )

  @doc "Removes `connection` as `actor`, as `fetch/2` reads it, keeping `reason` in its history."
  @spec remove(map(), Connection.t(), String.t() | nil) :: :ok | {:error, term()}
  def remove(actor, connection, reason \\ nil)

  def remove(%{site_id: nil} = actor, connection, reason) do
    connection
    |> Ash.Changeset.for_destroy(:master_destroy, %{reason: reason}, actor: actor)
    |> Ash.destroy()
  end

  def remove(actor, connection, reason),
    do:
      MishkaAutomation.destroy_connection(connection, %{reason: reason},
        actor: actor,
        tenant: actor.site_id
      )

  @doc """
  The latest entries of `connection`'s history (`MishkaAutomation.ConnectionChange`), newest
  first, with who did each as `actor` may see them, in one read in the connection's own site
  (`:of_connection`), a master's too: who did each (`by_text`) is loaded in that site, which a
  read across sites cannot do. Nothing when `actor` may not read them.
  """
  @spec history(map(), Connection.t()) :: [MishkaAutomation.ConnectionChange.t()]
  def history(actor, %Connection{id: id, site_id: site_id}) do
    MishkaAutomation.ConnectionChange
    |> Ash.Query.for_read(:of_connection, %{connection_id: id}, actor: actor, tenant: site_id)
    |> Ash.Query.load(:by_text)
    |> Ash.read(page: [limit: @history])
    |> case do
      {:ok, %{results: changes}} -> changes
      {:error, _refused} -> []
    end
  end

  @came_from 12

  @doc """
  The connections of what the reader came from, when it names one (`from`, as
  `MishkaAutomationWeb.Routes.connection_path/2` puts it), in `connection`'s site, as `actor`
  may read them, `connection` among them:

    * `"workflow:<id>"`: the connections its steps name (`MishkaAutomation.Workflow`'s
      `connections`, its draft's and its live version's), by name;
    * `"provider:<id>"`: the provider's keys, the connection named as its key and those named
      after it ("Anthropic key 2"), as the provider's page lists them.

  At most #{@came_from}, by name for a workflow and oldest first for a provider; `[]` for
  anything else, a workflow or provider `actor` may not read, or a list `connection` is not in.
  Two queries for a workflow (it, then its connections), one for a provider.
  """
  @spec came_from(map(), Connection.t(), String.t() | nil) :: [Connection.t()]
  def came_from(actor, %Connection{} = connection, "workflow:" <> id) do
    with id when is_binary(id) <- Helpers.uuid(id),
         {:ok, [%{connections: [_, _ | _] = names}]} <-
           MishkaAutomation.Workflow
           |> Ash.Query.filter(id == ^id)
           |> Ash.Query.select([:id, :site_id, :connections])
           |> Ash.read(actor: actor, tenant: connection.site_id, page: false) do
      connection
      |> siblings(actor, Ash.Query.filter(Connection, name in ^names))
      |> Enum.sort_by(&String.downcase(to_string(&1.name)))
    else
      _not_one -> []
    end
  end

  def came_from(actor, %Connection{} = connection, "provider:" <> id) do
    case MishkaAutomation.Settings.Sample.provider(id) do
      %{connection: name} when is_binary(name) ->
        query =
          Connection
          |> Ash.Query.filter(name == ^name or like(name, ^(name <> " %")))
          |> Ash.Query.sort(:inserted_at)

        siblings(connection, actor, query)

      _none ->
        []
    end
  end

  def came_from(_actor, _connection, _from), do: []

  defp siblings(connection, actor, query) do
    query
    |> Ash.Query.select([:id, :name, :slug, :site_id])
    |> Ash.Query.limit(@came_from)
    |> Ash.read(actor: actor, tenant: connection.site_id, page: false)
    |> case do
      {:ok, [_, _ | _] = found} ->
        if Enum.any?(found, &(&1.id == connection.id)), do: found, else: []

      _one_or_refused ->
        []
    end
  end

  defp form_id(round), do: "connection-form-#{round}"

  @impl true
  def render(assigns) do
    assigns = assign(assigns, window: @window, table: @table, form_id: form_id(assigns.round))

    ~H"""
    <div id={@id}>
      <Frame.part
        title={gettext("Connections")}
        sub={
          gettext(
            "Named credentials for this site. A secret is sealed when it is saved and is never shown again. Press a row to open it."
          )
        }
        flush
        testid="settings-connections"
      >
        <:tools>
          <Components.action_button
            variant={:primary}
            phx-click="new"
            phx-target={@myself}
            icon="plus"
            icon_size={13}
            icon_stroke="2.2"
            class="h-9! text-[12.5px]!"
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
          class="m-0 px-5 py-[11px] text-[11.5px] font-medium text-[#6f6d68]"
          data-testid="settings-connections-note"
        >
          {gettext(
            "A step receives a secret only while it runs. It is never written to a run row, a log or a page."
          )}
        </p>
      </Frame.part>

      <UIAdapter.window
        id={@window}
        icon="key"
        title={gettext("New connection")}
        sub={
          gettext(
            "Named credentials of this site. Steps and bots use it by its name, never by its secret."
          )
        }
        request_close={Windows.ask_close(@window)}
        class="sm:w-[min(780px,calc(100vw-48px))]"
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={Connection}
          current_user={@context.actor}
          submit={:external}
          notify_dirty
        />
        <:footer>
          <p class="m-0 flex-[1_1_200px] text-[11.5px] leading-[1.45] font-semibold text-[#6f6d68]">
            {gettext("The secret is sealed when it is saved. You can replace it, not read it.")}
          </p>
          <span class="flex-auto"></span>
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
