# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HubOAuthSignIn do
  @moduledoc """
  Signing in to the MCP hub with an OAuth access token (#175, `MishkaAutomation.Hub.OAuth`), on
  `"hub:sign_ins"` (`MishkaAutomation.Hub.Auth`). A token of three dotted parts is taken only when:

    * its `tenant` claim is the site of the request's host. The library checks the issuer and the
      audience against the token's own claim, so this is what keeps a token of one site off
      another (read before the signature, so an unknown site is never looked up);
    * its signature, issuer (`https://<site host>`), audience (`https://<site host>/mcp`) and
      expiry hold (`AshAuthentication.Oauth2Server.Jwt.verify/3`);
    * its scope names the address's group (`mcp:<group>`, `MishkaAutomation.Hub.OAuth.grants/2`); a
      token whose scope only reads makes its calls read only, whatever the sign-in's first one held.

  Then a token of a refresh-token family (`chain_id`) is asked one read: whether the family still
  has a token the OAuth server has not ended (`MishkaAutomation.HubOAuthToken`), so a family the
  agent or a reused refresh token ended stops at once, and makes no row. The agent's
  `MishkaAutomation.HubClient` is its sign-in's row (`:by_sign_in`, one read with its person and
  their permissions), made on its first call (`:sign_in`, named after the agent). A revoked row is refused by
  `MishkaAutomation.Hub.Auth`, whose checks of the person are the same as for a key.
  """

  use MishkaInstaller.Event.Hook, event: "hub:sign_ins", initial: %{priority: 20}

  require Ash.Query

  alias AshAuthentication.Oauth2Server.Jwt
  alias MishkaAutomation.Hub.{Auth, Group, OAuth}
  alias MishkaAutomation.{HubClient, HubOAuthClient, HubOAuthToken}
  alias MishkaAutomation.Tools.Handed

  @context %{private: %{ash_authentication?: true}}

  @impl true
  def call(%{token: token, site_id: site_id, group: %Group{} = group, client: nil} = data)
      when is_binary(token) and is_binary(site_id) do
    case String.split(token, ".") do
      [_head, _body, _signature] ->
        {:reply, :halt, %{data | client: client(token, site_id, group)}}

      _other ->
        {:reply, data}
    end
  end

  def call(data), do: {:reply, data}

  defp client(token, site_id, group) do
    with {:ok, %{"tenant" => ^site_id}} <- Joken.peek_claims(token),
         {:ok, claims} <- Jwt.verify(OAuth, token),
         given when given in [:read, :write] <- OAuth.grants(claims["scope"], group),
         true <- family_live?(claims, site_id),
         {:ok, client} <- found(claims, site_id, group, given) do
      client
    else
      _refused -> nil
    end
  end

  defp found(%{"sub" => user_id} = claims, site_id, group, given) do
    sign_in = claims["chain_id"] || claims["jti"]

    case read(sign_in, site_id) do
      {:ok, %HubClient{kind: :agent, user_id: ^user_id} = client} -> {:ok, held(client, given)}
      {:ok, nil} -> made(claims, sign_in, site_id, group, given)
      _other -> :error
    end
  end

  defp found(_claims, _site_id, _group, _given), do: :error

  # A token of the same sign-in may carry less than its first one: a token that reads only reads.
  defp held(client, :read), do: %{client | read_only: true}
  defp held(client, :write), do: client

  defp read(sign_in, site_id) do
    HubClient
    |> Ash.Query.for_read(:by_sign_in, %{site_id: site_id, sign_in: sign_in}, authorize?: false)
    |> Ash.Query.load(Auth.loads())
    |> Ash.read_one()
  end

  defp made(claims, sign_in, site_id, group, given) do
    input = %{
      name: claims["client_id"] |> name(site_id) |> Handed.clean(),
      group: group.key,
      read_only: given != :write,
      sign_in: sign_in,
      oauth_client: claims["client_id"],
      user_id: claims["sub"],
      made_by_id: claims["sub"]
    }

    with {:ok, _client} <-
           HubClient
           |> Ash.Changeset.for_create(:sign_in, input, authorize?: false, tenant: site_id)
           |> Ash.create() do
      read(sign_in, site_id)
    end
  end

  defp name(client_id, site_id) when is_binary(client_id) do
    client_id
    |> by_client_id()
    |> Ash.Query.select([:client_name])
    |> Ash.read_one(tenant: site_id, context: @context)
    |> case do
      {:ok, %{client_name: name}} when is_binary(name) -> String.slice(name, 0, 80)
      _unknown -> "Agent"
    end
  end

  defp name(_client_id, _site_id), do: "Agent"

  defp by_client_id("https://" <> _rest = url),
    do: Ash.Query.filter(HubOAuthClient, cimd_url == ^url)

  defp by_client_id(id), do: Ash.Query.filter(HubOAuthClient, id == ^id)

  defp family_live?(%{"chain_id" => chain_id}, site_id) do
    HubOAuthToken
    |> Ash.Query.filter(chain_id == ^chain_id and is_nil(revoked_at))
    |> Ash.exists?(tenant: site_id, context: @context)
  end

  defp family_live?(_claims, _site_id), do: true
end
