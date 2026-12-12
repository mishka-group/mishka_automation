# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.Actions do
  @moduledoc """
  What the MCP hub pages' head buttons do (`MishkaAutomation.Hooks.HubPage`), each called with the
  page's socket and the press's params, answering the socket.

  The hub page (#181): `new_key/2` opens the "New access key" window (a gervaz form of
  `MishkaAutomation.HubClient`, `:issue` or `:master_issue`), `add_server/2` the drawer that says
  outside servers come in #183.

  One client (#67): `change_scope/2` opens the "Change its access" window
  (`MishkaAutomation.Hub.Page.ScopeForm`), `ask_rotate/2` asks before it gives the key a new one
  (the page's `hub_do_rotate`), `ask_revoke/2` asks why before it ends the client for good (the
  page's `hub_do_revoke`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.Component, only: [assign: 3, update: 3]

  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}

  @doc "The window of a new access key, made afresh."
  @spec new_key(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def new_key(socket, _params) do
    socket
    |> assign(:making_key?, true)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open("hub-key-window")
  end

  @doc "The drawer that says what an outside server will be, and where it is planned."
  @spec add_server(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def add_server(socket, _params) do
    socket
    |> assign(:drawer, {:more, "servers"})
    |> Windows.open("hub-drawer", :drawer)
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
      title: gettext(~s(Rotate the key of "%{name}"?), name: client.name),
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
      title: gettext(~s(Revoke "%{name}"?), name: client.name),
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
end
