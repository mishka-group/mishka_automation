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

    * **Keys and agents**: the hub's Clients table (`MishkaAutomation.HubClient`'s
      `:hub_clients`) kept to the clients that act as them, each opening One client; one that
      still works has **Revoke**, which asks why first.
    * **Sign-ins at outside servers**: the sign-ins table (`MishkaAutomation.HubSignIn`'s
      `:hub_sign_ins`) kept to them, each with **End the sign-in**, which asks first.

  A site admin reads their own site's rows, a master the site picked or every site. Both tables
  are live: a key the person makes, a sign-in they end, slides in or out.

  ## Test ids

  `person-agent-access`, `person-agent-clients`, `person-agent-sign-ins`; the rows' own in
  `MishkaAutomationWeb.Templates.HubClientRows` and `MishkaAutomationWeb.Templates.HubSignInRows`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{HubClient, HubSignIn}
  alias MishkaAutomationWeb.Components

  @card "rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"

  @impl true
  def update(%{heard: _message}, socket), do: {:ok, socket}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign(clients: HubClient, sign_ins: HubSignIn, card: @card)

    {:ok, new_socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="person-agent-access">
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
