# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.PersonAccess do
  @moduledoc """
  "Agent access" on One person (#176, #182), a `:tab` part of `automation.person`
  (`MishkaAutomation.Hooks.HubPage`) for a holder of the hub's manage area: what reaches the MCP
  hub as this person, a LiveComponent given the person as `record` and `%{actor:, site_id:,
  record:}` as `context`. It holds its own windows: the person page hands it what it hears as
  `heard:` and opens a window it draws on `{:person_window, ...}`
  (`MishkaAutomationWeb.Live.Admin.Dashboard.People.Show`).

    * **MCPs they may use** (owner item 5): the built-in MCPs they may use through their
      permissions, as chips (`MishkaAutomation.Hub.Auth.groups_for/2`, no query), then the MCPs
      made on their site that they may use, or whose list waits for them: `MishkaAutomation.HubMcp`'s
      `:hub_mcps` table in its `:person` view with the hidden `person` filter, drawn by
      `MishkaAutomationWeb.Templates.PersonMcpRows`, each row to the MCP's page. For a holder of
      the hub's manage area on the person's site (a master on any), **Add to an MCP** opens the
      list form of `MishkaAutomation.HubMcpPerson` with the person handed and read only, and a
      row they are listed on has **Take off**, which asks first and has Undo
      (`MishkaAutomationWeb.Hub.Actions.person_off/3`). A master is never listed: their page
      has no buttons.
    * **Keys and agents**: the hub's Clients table (`MishkaAutomation.HubClient`'s
      `:hub_clients`) kept to the clients that act as them, each opening One client; one that
      still works has **Revoke**, which asks why first.
    * **Sign-ins at outside servers**: the sign-ins table (`MishkaAutomation.HubSignIn`'s
      `:hub_sign_ins`) kept to them, each with **End the sign-in**, which asks first.

  A site admin reads their own site's rows, a master the site picked or every site; the person's
  own site decides what "MCPs they may use" lists. Every table is live: a key the person makes, a
  sign-in they end, slides in or out; the MCPs follow the MCPs, their lists and their keys
  (`MishkaAutomation.Resources.Fragments.HubMcpAdmin`'s realtime), so an MCP they are put on, on
  the MCP page or anywhere else, slides in, and one they are taken off leaves.

  ## Test ids

  `person-agent-access`, `person-agent-mcps`, `person-agent-built-in` (each chip
  `person-agent-built-in-chip` with `data-key`), `person-agent-clients`, `person-agent-sign-ins`;
  the rows' own in `MishkaAutomationWeb.Templates.PersonMcpRows`,
  `MishkaAutomationWeb.Templates.HubClientRows` and `MishkaAutomationWeb.Templates.HubSignInRows`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Auth
  alias MishkaAutomation.{HubClient, HubMcp, HubMcpPerson, HubSignIn}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Hub.{Actions, McpWindow}
  alias MishkaAutomationWeb.Templates.PersonMcpRows
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.JS

  @mcps "person-agent-mcps-table"
  @window "person-mcp-window"
  @part "automation.person.agent_access"
  @square "mk-b2 inline-flex size-8 flex-none cursor-pointer items-center justify-center rounded-lg border border-[#ecebe6] bg-[#faf9f6] text-[#5c5a54] no-underline max-[640px]:size-11"
  @card "rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign(clients: HubClient, sign_ins: HubSignIn, mcps: HubMcp, card: @card)
      |> assign(mcps_table: @mcps, template: PersonMcpRows, window_id: @window)
      |> assign_new(:window, fn -> nil end)
      |> assign_new(:round, fn -> 0 end)
      |> assign(:lists?, lists?(assigns.context.actor, assigns.record))
      |> built_in()

    {:ok, new_socket}
  end

  @impl true
  def handle_event("add_to_mcp", _params, %{assigns: %{lists?: true}} = socket),
    do: {:noreply, open(socket, :add)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp open(socket, window) do
    send(self(), {:person_window, :open, @window})

    socket
    |> assign(:window, window)
    |> update(:round, &(&1 + 1))
  end

  defp close(socket) do
    send(self(), {:person_window, :close, @window})
    assign(socket, :window, nil)
  end

  defp heard(socket, {:form_saved, :create, %HubMcpPerson{}}) do
    Toast.send_toast(:ok, gettext("On the list. They may get a key on it now."))
    close(socket)
  end

  defp heard(socket, {:form_cancelled, HubMcpPerson}), do: close(socket)

  defp heard(socket, {:toast_undo, {:hub_mcp_person_back, back}}) do
    {tone, text} = Actions.person_back(socket.assigns.context.actor, back)
    Toast.send_toast(tone, text)
    socket
  end

  defp heard(socket, _message), do: socket

  @doc """
  Whether `reader` may put `person` on an MCP's list and take them off from their page: the hub's
  manage area on the person's site, a master on any; never for a master, who is on no list.
  """
  @spec lists?(map() | nil, map()) :: boolean()
  def lists?(_reader, %{site_id: nil}), do: false
  def lists?(%{site_id: nil} = reader, _person), do: McpWindow.manage?(reader)

  def lists?(%{site_id: site_id} = reader, %{site_id: site_id}),
    do: McpWindow.manage?(reader)

  def lists?(_reader, _person), do: false

  # The built-in MCPs, from the person's permissions: one read of them, once a person.
  defp built_in(%{assigns: %{built_in_for: id}} = socket) when id == socket.assigns.record.id,
    do: socket

  defp built_in(%{assigns: %{record: %{id: id, site_id: site_id}}} = socket)
       when is_binary(site_id) do
    groups =
      case Ash.get(User, id, load: [permissions: [:name]], authorize?: false, tenant: nil) do
        {:ok, person} -> Auth.groups_for(person, site_id)
        _gone -> []
      end

    assign(socket, built_in: groups, built_in_for: id)
  end

  defp built_in(%{assigns: %{record: %{id: id}}} = socket),
    do: assign(socket, built_in: :master, built_in_for: id)

  @doc "The id of the tab's table of MCPs, which the person page refreshes after a change."
  @spec mcps_table() :: String.t()
  def mcps_table, do: @mcps

  @doc """
  The buttons of one row of "MCPs they may use" (`MishkaAutomationWeb.Templates.PersonMcpRows`):
  Take off, on a row they are listed on, for a reader who may (`lists?/2`, read off the table's
  reader), and Open, to the MCP's page.
  """
  attr(:mcp, :map, required: true)
  attr(:on, :map, required: true)
  attr(:state, :map, required: true)

  def row_actions(assigns) do
    assigns =
      assign(assigns,
        square: @square,
        off?: is_binary(assigns.on.listed_id) and McpWindow.manage?(assigns.state.current_user)
      )

    ~H"""
    <Components.action_button
      :if={@off?}
      variant={:secondary}
      phx-click={JS.push("part_" <> part(), value: %{do: "ask_off", id: @on.listed_id})}
      class="h-8 flex-none px-3 text-xs max-[640px]:h-11"
      data-testid="person-mcp-off"
    >
      {gettext("Take off")}
    </Components.action_button>
    <.link
      navigate={Routes.hub_mcp_path(@mcp.key, site: @mcp.site_id)}
      class={@square}
      aria-label={gettext("Open")}
      title={gettext("Open")}
      data-testid="person-mcp-open"
    >
      <Components.glyph name="arrow-right" size={13} />
    </.link>
    """
  end

  defp part, do: @part

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="person-agent-access">
      <section class={@card} data-testid="person-agent-mcps">
        <div class="flex flex-wrap items-start justify-between gap-3">
          <div class="min-w-0">
            <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("MCPs they may use")}
            </h2>
            <p class="m-0 mt-1 text-xs font-medium text-[#6f6d68]">
              {gettext(
                "An agent signs in to one of these as this person, never with more than they hold."
              )}
            </p>
          </div>
          <div :if={@lists?} class="flex flex-wrap gap-2" data-testid="person-mcp-buttons">
            <Components.action_button
              icon="plus"
              phx-click="add_to_mcp"
              phx-target={@myself}
              data-testid="person-mcp-add"
            >
              {gettext("Add to an MCP")}
            </Components.action_button>
          </div>
        </div>
        <div
          class="mt-3 flex flex-wrap items-center gap-1.5 text-xs font-medium text-[#6f6d68]"
          data-testid="person-agent-built-in"
        >
          <span :if={@built_in == :master}>{gettext("A master may use every MCP.")}</span>
          <span :if={@built_in != :master}>{gettext("Built in:")}</span>
          <.link
            :for={group <- (is_list(@built_in) && @built_in) || []}
            navigate={Routes.hub_mcp_path(group.key)}
            class="rounded-[7px] bg-[#f2f1ec] px-2 py-0.5 text-[11px] font-bold text-[#3a382f] no-underline"
            data-testid="person-agent-built-in-chip"
            data-key={group.key}
          >
            {group.label}
          </.link>
          <span :if={@built_in == []}>{gettext("none")}</span>
          <span :if={@built_in != :master}>{gettext("through their permissions")}</span>
        </div>
        <div class="-mx-5 mt-3">
          <.live_component
            module={MishkaGervaz.Table.Web.Live}
            id={@mcps_table}
            resource={@mcps}
            view={:person}
            template={@template}
            current_user={@context.actor}
            fixed_filters={%{person: @record.id}}
          />
        </div>
      </section>
      <section class={@card} data-testid="person-agent-clients">
        <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("Keys and agents")}
        </h2>
        <p class="m-0 mt-1 text-xs font-medium text-[#6f6d68]">
          {gettext(
            "Each acts as this person on the MCP hub, never with more than they hold. Revoke ends one for good: its next call is refused."
          )}
        </p>
        <div class="mt-3">
          <.live_component
            module={MishkaGervaz.Table.Web.Live}
            id="person-agent-clients-table"
            resource={@clients}
            current_user={@context.actor}
            fixed_filters={%{person: @record.id}}
          />
        </div>
      </section>
      <section class={@card} data-testid="person-agent-sign-ins">
        <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("Sign-ins at outside servers")}
        </h2>
        <p class="m-0 mt-1 text-xs font-medium text-[#6f6d68]">
          {gettext(
            "A server where each person signs in calls the service with their own account. Ending a sign-in hides its tools from them until they sign in again."
          )}
        </p>
        <div class="mt-3">
          <.live_component
            module={MishkaGervaz.Table.Web.Live}
            id="person-agent-sign-ins-table"
            resource={@sign_ins}
            current_user={@context.actor}
            fixed_filters={%{person: @record.id}}
          />
        </div>
      </section>
      <.add_window
        :if={@window == :add}
        round={@round}
        reader={@context.actor}
        person={@record}
        id={@window_id}
      />
    </div>
    """
  end

  attr(:id, :string, required: true)
  attr(:round, :integer, required: true)
  attr(:reader, :map, required: true)
  attr(:person, :map, required: true)

  defp add_window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "person-mcp-add-form-#{assigns.round}")
      |> assign(:resource, HubMcpPerson)
      |> assign(:defaults, add_defaults(assigns.reader, assigns.person))

    ~H"""
    <UIAdapter.window
      id={@id}
      icon="layers"
      title={gettext("Add {$name} to an MCP", name: MishkaAutomation.People.display(@person))}
      sub={gettext("Only the people on its list, and a master, may use it.")}
      request_close={Windows.ask_close(@id)}
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@reader}
        submit={:external}
        defaults={@defaults}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button phx-click={Windows.ask_close(@id)}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="person-mcp-add-save"
        >
          {gettext("Put on the list")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  defp add_defaults(%{site_id: nil}, person), do: %{user_id: person.id, site_id: person.site_id}
  defp add_defaults(_reader, person), do: %{user_id: person.id}
end
