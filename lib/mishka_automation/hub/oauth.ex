# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.OAuth do
  @moduledoc """
  The MCP hub's OAuth 2.1 server (#175, ADR 0021), on `ash_authentication_oauth2_server`: an
  agent with no key signs in through the browser, as one person on one site, and gets a token that
  the hub accepts like a key (`MishkaAutomation.Hub.SignIns.OAuth`).

  Every site is its own server:

    * the issuer is the site's own address (`https://<site host>`), the protected resource
      `https://<site host>/mcp`, both from the site in the request (`MishkaAutomation.Hub.OAuth.Secrets`,
      resolved with `%{tenant: site_id}`);
    * every row (`MishkaAutomation.HubOAuthClient`, `HubOAuthCode`, `HubOAuthToken`,
      `HubOAuthConsent`) belongs to one site, and the token names it in its `tenant` claim;
    * the library checks a token's issuer and audience against its own `tenant` claim, so a token
      of site A verifies on site B's host: the hub compares the claim with the host's site itself.

  A scope names one group: `mcp:<group>` lets the agent read, `mcp:<group>:write` lets it change
  things too, which only a master or staff of the site may approve, never a site user (the consent
  page); the agent still changes only what its person may change. The scopes are read from the
  groups of `"hub:groups"` when asked (`scopes/0`), so an extension's group is a scope at once.

  Client metadata documents (an https address as `client_id`) are on. Dynamic registration
  (`POST /oauth/register`) is on in the library and closed per site by the site's own setting,
  off by default (`MishkaAutomation.Hub.Settings`); `MishkaAutomationWeb.Hub.OAuthController`
  answers `404` for a site that has not opened it.

  Lifetimes are the library's: an access token one hour, a refresh token 30 days, a code ten
  minutes.
  """

  use AshAuthentication.Oauth2Server,
    otp_app: :mishka_automation,
    user_resource: MishkaCmsCore.Accounts.User,
    issuer_url: {MishkaAutomation.Hub.OAuth.Secrets, []},
    resource_url: {MishkaAutomation.Hub.OAuth.Secrets, []},
    signing_secret: {MishkaAutomation.Hub.OAuth.Secrets, []},
    client_resource: MishkaAutomation.HubOAuthClient,
    authorization_code_resource: MishkaAutomation.HubOAuthCode,
    refresh_token_resource: MishkaAutomation.HubOAuthToken,
    consent_resource: MishkaAutomation.HubOAuthConsent,
    scopes: {MishkaAutomation.Hub.OAuth, :all_scopes, []},
    dcr_enabled?: true,
    cimd_enabled?: true,
    cimd_fetcher:
      Application.compile_env(
        :mishka_automation,
        [:hub_oauth, :cimd_fetcher],
        AshAuthentication.Oauth2Server.CIMD.ReqFetcher
      )

  alias MishkaAutomation.Hub.{Catalog, Group}

  @lead "mcp:"
  @write ":write"

  @doc "Every scope the server knows: `mcp:<group>` and `mcp:<group>:write` for each group."
  @spec all_scopes() :: [String.t()]
  def all_scopes, do: Enum.flat_map(Catalog.groups(), &[scope(&1), scope(&1) <> @write])

  @doc "The scope that lets an agent read the group `group` (`mcp:content`)."
  @spec scope(Group.t()) :: String.t()
  def scope(%Group{key: key}), do: @lead <> key

  @doc """
  What a granted scope string gives on `group`: `:write`, `:read`, or nil when it names the group
  in neither form.

      OAuth.grants("mcp:content mcp:read", content) #=> :read
  """
  @spec grants(String.t() | nil, Group.t()) :: :read | :write | nil
  def grants(scopes, %Group{} = group) when is_binary(scopes) do
    words = String.split(scopes, " ", trim: true)
    read = scope(group)

    cond do
      (read <> @write) in words -> :write
      read in words -> :read
      true -> nil
    end
  end

  def grants(_scopes, _group), do: nil

  @doc """
  The groups a scope string names, each with what it gives, in the order of the groups:
  `[{%Group{key: "content"}, :read}]`.
  """
  @spec groups_of(String.t() | nil) :: [{Group.t(), :read | :write}]
  def groups_of(scopes) do
    for group <- Catalog.groups(), given = grants(scopes, group), given != nil, do: {group, given}
  end

  @doc "The ids of every site, from the site cache, for the library's expunger (one pass per site)."
  @spec site_ids() :: [String.t()]
  def site_ids, do: Enum.map(MishkaCmsCore.Runtime.States.SiteState.stream(), & &1.id)
end
