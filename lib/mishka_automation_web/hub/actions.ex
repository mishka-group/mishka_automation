# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.Actions do
  @moduledoc """
  What the MCP hub pages' head buttons do (`MishkaAutomation.Hooks.HubPage`), each called with the
  page's socket and the press's params, answering the socket.

  The hub page (#181): `new_key/2` opens the "New access key" window (a gervaz form of
  `MishkaAutomation.HubClient`, `:issue` or `:master_issue`), `own_access/2` the reader's own
  Agent access page, `add_server/2` the "Add a server"
  window (a gervaz form of `MishkaAutomation.HubServer`, `:add` or `:master_add`).

  One client (#67): `change_scope/2` opens the "Change its access" window
  (`MishkaAutomation.Hub.Page.ScopeForm`), `ask_rotate/2` asks before it gives the key a new one
  (the page's `hub_do_rotate`), `ask_revoke/2` asks why before it ends the client for good (the
  page's `hub_do_revoke`).

  One outside server (#66): `sign_in/2` sends the person to sign in there, `check_server/2` and
  `refresh_server/2` ask the server now, `edit_server/2` opens the server's form, `ask_pause/2`
  asks before it pauses (the page's `hub_do_pause`), `resume_server/2` turns it on, and
  `ask_remove/2` asks why before it removes it (the page's `hub_do_remove`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.Component, only: [assign: 3, update: 3]

  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaGervaz.Toast

  @doc "The window of a new access key, made afresh."
  @spec new_key(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def new_key(socket, _params) do
    socket
    |> assign(:making_key?, true)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open("hub-key-window")
  end

  @doc """
  Opens the reader's own Agent access page on the page's site, wherever the owner moved it
  (`MishkaAutomation.Provision.agent_access_path/1`), or says the site has none yet.
  """
  @spec own_access(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def own_access(%{assigns: %{current_user: %{site_id: site_id}}} = socket, _params)
      when is_binary(site_id) do
    case MishkaAutomation.Provision.agent_access_path(site_id) do
      path when is_binary(path) ->
        Phoenix.LiveView.redirect(socket, to: path)

      nil ->
        Phoenix.LiveView.put_flash(
          socket,
          :error,
          gettext("This site has no Agent access page yet: set it up on this page first.")
        )
    end
  end

  def own_access(socket, _params), do: socket

  @doc "The window of a new outside server, made afresh (#183)."
  @spec add_server(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def add_server(socket, _params) do
    socket
    |> assign(:adding_server?, true)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open("hub-server-window")
  end

  @doc "The window that changes a client's group, read only and calls a minute, with a reason."
  @spec change_scope(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def change_scope(socket, _params) do
    socket
    |> assign(:scoping?, true)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open("hub-scope-window")
  end

  @doc "Asks before the client's key is rotated: the old key stops at once."
  @spec ask_rotate(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def ask_rotate(%{assigns: %{client: client}} = socket, _params) do
    confirm = [
      title: gettext("Rotate the key of \"{$name}\"?", name: client.name),
      body:
        gettext(
          "It gets a new key, shown once. The old key stops at once: whatever uses it must take the new one."
        ),
      confirm_label: gettext("Rotate it")
    ]

    Ask.ask(socket, confirm, client, "hub_do_rotate", %{"id" => client.id})
  end

  @doc "Asks why before the client is revoked: it ends for good, never undone."
  @spec ask_revoke(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def ask_revoke(%{assigns: %{client: client}} = socket, _params) do
    confirm = [
      title: gettext("Revoke \"{$name}\"?", name: client.name),
      body:
        gettext(
          "It ends for good and cannot be undone. Its next call is refused. Its calls stay in the log."
        ),
      tone: :danger,
      confirm_label: gettext("Revoke it"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("The script that used it is gone"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, client, "hub_do_revoke", %{"id" => client.id})
  end

  @doc "Sends the person to sign in at the page's server with their own account."
  @spec sign_in(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def sign_in(%{assigns: %{server: server}} = socket, _params),
    do:
      Phoenix.LiveView.redirect(socket,
        to: MishkaAutomationWeb.Routes.hub_server_sign_in_path(server.id)
      )

  @doc "Asks the page's server now whether it answers."
  @spec check_server(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def check_server(socket, _params), do: server_now(socket, :check)

  @doc "Reads the page's server's tools again now."
  @spec refresh_server(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def refresh_server(socket, _params), do: server_now(socket, :refresh)

  defp server_now(%{assigns: %{server: server, current_user: user}} = socket, action) do
    result =
      server
      |> Ash.Changeset.for_update(action, %{}, actor: user, tenant: server.site_id)
      |> Ash.update()

    case result do
      {:ok, %{last_error: nil} = done} ->
        socket |> assign(:server, done) |> Toast.push(:ok, answered(action, done))

      {:ok, done} ->
        socket |> assign(:server, done) |> Toast.push(:error, done.last_error)

      {:error, _error} ->
        Toast.push(socket, :error, gettext("The server could not be asked now."))
    end
  end

  defp answered(:check, _server), do: gettext("It answers.")

  defp answered(:refresh, server),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{It has 1 tool.}}\n* {{It has {$count} tools.}}",
        count: length(server.tools)
      )

  @doc "The window that changes the page's server."
  @spec edit_server(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def edit_server(socket, _params) do
    socket
    |> assign(:editing?, true)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open("hub-server-window")
  end

  @doc "Asks before the page's server is paused: its tools leave the hub until it is turned on."
  @spec ask_pause(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def ask_pause(%{assigns: %{server: server}} = socket, _params) do
    confirm = [
      title: gettext("Pause \"{$name}\"?", name: server.name),
      body:
        gettext(
          "Its tools leave the hub and every call to one is refused, until you turn it on again."
        ),
      confirm_label: gettext("Pause it"),
      reason: [label: gettext("Why"), placeholder: gettext("It answers wrongly today")]
    ]

    Ask.ask(socket, confirm, server, "hub_do_pause", %{"id" => server.id})
  end

  @doc "Turns the page's server on again: the hub reads its tools again."
  @spec resume_server(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def resume_server(%{assigns: %{server: server, current_user: user}} = socket, _params) do
    result =
      server
      |> Ash.Changeset.for_update(:resume, %{}, actor: user, tenant: server.site_id)
      |> Ash.update()

    case result do
      {:ok, done} ->
        socket
        |> assign(:server, done)
        |> Toast.push(:ok, gettext("It is on. The hub reads its tools now."))

      {:error, _error} ->
        Toast.push(socket, :error, gettext("It could not be turned on."))
    end
  end

  @doc "Asks why before the page's server is removed: its tools and sign-ins go for good."
  @spec ask_remove(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def ask_remove(%{assigns: %{server: server}} = socket, _params) do
    confirm = [
      title: gettext("Remove \"{$name}\"?", name: server.name),
      body:
        gettext(
          "Its tools leave the hub at once, for every agent and workflow. Its key and every person's sign-in there are deleted. Its calls stay in the log. It cannot be undone."
        ),
      tone: :danger,
      confirm_label: gettext("Remove it"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("We stopped using it"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, server, "hub_do_remove", %{"id" => server.id})
  end
end
