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
      `MishkaAutomationWeb.Templates.PersonMcpRows`, each row to the MCP's page.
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
  alias MishkaAutomation.{HubClient, HubMcp, HubSignIn}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Templates.PersonMcpRows
  alias MishkaCmsCore.Accounts.User

  @mcps "person-agent-mcps-table"
  @square "mk-b2 inline-flex size-8 flex-none cursor-pointer items-center justify-center rounded-lg border border-[#ecebe6] bg-[#faf9f6] text-[#5c5a54] no-underline max-[640px]:size-11"
  @card "rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"

  @impl true
  def update(%{heard: _message}, socket), do: {:ok, socket}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign(clients: HubClient, sign_ins: HubSignIn, mcps: HubMcp, card: @card)
      |> assign(mcps_table: @mcps, template: PersonMcpRows)
      |> built_in()

    {:ok, new_socket}
  end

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
  Open, to the MCP's page.
  """
  attr(:mcp, :map, required: true)
  attr(:on, :map, required: true)
  attr(:state, :map, required: true)

  def row_actions(assigns) do
    assigns = assign(assigns, square: @square)

    ~H"""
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

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="person-agent-access">
      <section class={@card} data-testid="person-agent-mcps">
        <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("MCPs they may use")}
        </h2>
        <p class="m-0 mt-1 text-xs font-medium text-[#6f6d68]">
          {gettext(
            "An agent signs in to one of these as this person, never with more than they hold."
          )}
        </p>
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
    </div>
    """
  end
end
