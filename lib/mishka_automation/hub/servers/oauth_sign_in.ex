# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Servers.OAuthSignIn do
  @moduledoc """
  The `oauth` sign-in of an outside server (`MishkaAutomation.Hub.ServerAuth`): each person signs
  in once with their own account at the service, and a call then runs with their tokens, never
  another person's. The flow, the token refresh and the address checks of every URL the server
  names are Ash AI's (`AshAi.Mcp.OAuth`); this module is the store it keeps them in
  (`AshAi.Mcp.OAuth.Store`), on the hub's own rows:

    * a person's tokens: their `MishkaAutomation.HubSignIn` row, sealed (`MishkaCmsCore.Settings.seal/2`);
    * the client the authorization server registered for the server: the server's row
      (`oauth_client`), sealed;
    * a sign-in in progress: the person's row, by the SHA-256 of its `state`, until they come back;
    * the lock a refresh runs under: `:global.trans/3` on the server and the person, across the
      nodes, holding no database connection while the authorization server answers.

  The store's options are `%{site_id:, server_id:}`; the server's address Ash AI passes is not
  trusted to name the row, but a person's token is handed out only while it equals the address the
  token was got for, so changing a server's address never sends anyone's token to the new one. `start/3` and `finish/2` are the browser's two steps
  (`MishkaAutomationWeb.Hub.SignInController`).
  """

  @behaviour MishkaAutomation.Hub.ServerAuth
  @behaviour AshAi.Mcp.OAuth.Store

  require Ash.Query

  alias AshAi.Mcp.OAuth
  alias AshAi.Mcp.OAuth.{Client, Pending, Token}
  alias MishkaAutomation.Hub.Servers
  alias MishkaAutomation.{HubServer, HubSignIn}

  @salt "mishka_automation hub server sign-in"

  @impl MishkaAutomation.Hub.ServerAuth
  def auth(_server, nil), do: nil
  def auth(server, user), do: {OAuth, options(server, user)}

  @impl MishkaAutomation.Hub.ServerAuth
  def per_person?, do: true

  @doc """
  Where to send `user` to sign in at `server`, coming back to `redirect_uri`: `{:ok, url}`, or
  `{:error, reason}` when the server names no authorization server the hub may reach.
  """
  @spec start(struct(), struct(), String.t()) :: {:ok, String.t()} | {:error, term()}
  def start(server, user, redirect_uri) do
    opts = Keyword.put(options(server, user), :redirect_uri, redirect_uri)

    with {:ok, url, _pending} <- OAuth.authorize_url(server.url, user.id, opts),
         do: {:ok, url}
  end

  @doc """
  Ends a sign-in in progress with what the authorization server sent back (`code`, `state`): the
  person's tokens are kept and `{:ok, server}` names the server; a state of no sign-in of `user`,
  or one over #{2048} letters (no query is made for it), is `{:error, :unknown_state}`.
  """
  @spec finish(map(), struct()) :: {:ok, struct()} | {:error, term()}
  def finish(%{"state" => state} = params, user)
      when is_binary(state) and byte_size(state) <= 2048 do
    with {:ok, sign_in} <- pending_row(state),
         true <- sign_in.user_id == user.id || {:error, :unknown_state},
         {:ok, server} <-
           Ash.get(HubServer, sign_in.server_id, authorize?: false, tenant: sign_in.site_id),
         {:ok, _token, _pending} <- OAuth.handle_callback(params, user.id, options(server, user)) do
      {:ok, server}
    end
  end

  def finish(_params, _user), do: {:error, :unknown_state}

  defp options(server, user),
    do: [
      store: {__MODULE__, %{site_id: server.site_id, server_id: server.id}},
      owner: user.id,
      client_name: "Mishka Automation",
      allowed_private_hosts: Servers.private_hosts()
    ]

  ## The store

  @impl AshAi.Mcp.OAuth.Store
  def get_client(_server, issuer, %{site_id: site_id, server_id: server_id}) do
    with {:ok, %{oauth_client: sealed}} <-
           Ash.get(HubServer, server_id, authorize?: false, tenant: site_id),
         %{} = map <- opened(sealed),
         %Client{issuer: ^issuer} = client <- Client.from_map(map) do
      {:ok, client}
    else
      _none -> :error
    end
  end

  @impl AshAi.Mcp.OAuth.Store
  def put_client(_server, %Client{} = client, %{site_id: site_id, server_id: server_id}) do
    with {:ok, row} <- Ash.get(HubServer, server_id, authorize?: false, tenant: site_id),
         {:ok, _row} <-
           row
           |> Ash.Changeset.for_update(:put_client, %{sealed: sealed(Client.to_map(client))},
             authorize?: false
           )
           |> Ash.update() do
      :ok
    end
  end

  @impl AshAi.Mcp.OAuth.Store
  def get_token(server, owner, %{site_id: site_id, server_id: server_id}) do
    with %HubSignIn{sealed_token: sealed} when is_binary(sealed) <-
           row(site_id, server_id, owner),
         %{} = map <- opened(sealed),
         %Token{} = token <- Token.from_map(map),
         true <- for_server?(token, server) do
      {:ok, token}
    else
      _none_or_elsewhere -> :error
    end
  end

  # A token is handed out only for the address it was got for: a server whose address a person
  # with the manage area changed asks each person to sign in again, and never sends their token to
  # the new address.
  defp for_server?(%Token{server_url: url}, server) when is_binary(url) and is_binary(server),
    do: OAuth.canonical_resource(url) == {:ok, server}

  defp for_server?(_token, _server), do: false

  @impl AshAi.Mcp.OAuth.Store
  def put_token(_server, owner, %Token{} = token, %{site_id: site_id, server_id: server_id}) do
    HubSignIn
    |> Ash.Changeset.for_create(
      :keep_token,
      %{
        server_id: server_id,
        user_id: owner,
        scope: token.scope,
        expires_at: token.expires_at,
        sealed: sealed(Token.to_map(token))
      },
      authorize?: false,
      tenant: site_id
    )
    |> Ash.create()
    |> done()
  end

  @impl AshAi.Mcp.OAuth.Store
  def delete_token(_server, owner, %{site_id: site_id, server_id: server_id}) do
    case row(site_id, server_id, owner) do
      %HubSignIn{} = sign_in ->
        sign_in
        |> Ash.Changeset.for_destroy(:forget_token, %{}, authorize?: false)
        |> Ash.destroy()

        :ok

      nil ->
        :ok
    end
  end

  @impl AshAi.Mcp.OAuth.Store
  def with_lock(_server, owner, fun, %{server_id: server_id}),
    do: :global.trans({{__MODULE__, server_id, owner}, self()}, fun, [node() | Node.list()])

  @impl AshAi.Mcp.OAuth.Store
  def put_pending(%Pending{} = pending, %{site_id: site_id, server_id: server_id}) do
    HubSignIn
    |> Ash.Changeset.for_create(
      :keep_pending,
      %{
        server_id: server_id,
        user_id: pending.owner,
        hash: digest(pending.state),
        sealed: sealed(Pending.to_map(pending))
      },
      authorize?: false,
      tenant: site_id
    )
    |> Ash.create()
    |> done()
  end

  @impl AshAi.Mcp.OAuth.Store
  def take_pending(state, _opts) do
    with {:ok, sign_in} <- pending_row(state),
         %{} = map <- opened(sign_in.sealed_pending),
         {:ok, _taken} <-
           sign_in
           |> Ash.Changeset.for_update(:take_pending, %{},
             authorize?: false,
             tenant: sign_in.site_id
           )
           |> Ash.update() do
      {:ok, Pending.from_map(map)}
    else
      _none -> :error
    end
  end

  defp pending_row(state) when is_binary(state) do
    HubSignIn
    |> Ash.Query.for_read(:by_pending, %{hash: digest(state)}, authorize?: false)
    |> Ash.read_one()
    |> case do
      {:ok, %HubSignIn{} = sign_in} -> {:ok, sign_in}
      _none -> {:error, :unknown_state}
    end
  end

  defp row(site_id, server_id, owner) do
    HubSignIn
    |> Ash.Query.filter(server_id == ^server_id and user_id == ^owner)
    |> Ash.read_one!(authorize?: false, tenant: site_id)
  end

  defp done({:ok, _row}), do: :ok
  defp done({:error, error}), do: {:error, error}

  defp sealed(map), do: map |> Jason.encode!() |> MishkaCmsCore.Settings.seal(@salt)

  defp opened(sealed) do
    with text when is_binary(text) <- MishkaCmsCore.Settings.open(sealed, @salt),
         {:ok, %{} = map} <- Jason.decode(text) do
      map
    else
      _unreadable -> nil
    end
  end

  defp digest(state), do: :sha256 |> :crypto.hash(state) |> Base.encode16(case: :lower)
end
