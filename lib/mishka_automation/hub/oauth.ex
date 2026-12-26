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
  things too, which only a master or staff of the site may approve, never a site user; the agent
  still changes only what its person may change. An agent asks for either or both, and the consent
  page asks the person which one it gets: the code carries what they picked (`granted/2`), and the
  token's own `scope` tells the agent (RFC 6749, 3.3). The scopes are read from the
  groups of `"hub:groups"` on the request's site when asked (`groups_of/2`), so an extension's
  group, and an MCP the site made (#188), is a scope at once, on that site only. The site's public
  documents name the groups in code (`all_scopes/1`); a made MCP's scope stands at its own address.
  An open MCP (`access: :open`) is never one: nobody signs in to it, so `mcp:<key>` of an open
  MCP is `invalid_scope` and is in no list.

  The library's own scope list has no site, so its check is off (`enforce_scopes?: false`, ADR
  0022) and the consent page is the one check: every word of a requested scope must name a group
  of the site (`groups_of/2`), or the request is `invalid_scope`. The library is handed the groups
  every site has (`all_scopes/0`) for what it writes on a registered agent.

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
    enforce_scopes?: false,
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

  @doc """
  The scopes of `site_id` that its public documents name: what an agent may ask for (`scopes_of/1`)
  of each group its code has and the site did not turn off; with no site, of every group in code.
  An MCP the site made is named by its own address alone
  (`/.well-known/oauth-protected-resource/mcp/<address>`, and the door's answer to a call with no
  sign-in), where its agent reads the scope to ask for.
  """
  @spec all_scopes(String.t() | nil) :: [String.t()]
  def all_scopes(site_id \\ nil),
    do:
      site_id
      |> Catalog.groups()
      |> Enum.reject(&(Group.made?(&1) or Group.open?(&1)))
      |> Enum.flat_map(&scopes_of/1)

  @doc """
  The scopes an agent may ask for on `group`: `mcp:<group>`, and `mcp:<group>:write` unless the group
  only reads (`MishkaAutomation.Hub.Group.only_reads?/1`). A client asks for every scope a document
  lists, whoever its person is; the consent page gives what that person may give.
  """
  @spec scopes_of(Group.t()) :: [String.t()]
  def scopes_of(%Group{} = group) do
    case Group.only_reads?(group) do
      true -> [scope(group)]
      false -> [scope(group), scope(group) <> @write]
    end
  end

  @doc "The scope that lets an agent read the group `group` (`mcp:content`)."
  @spec scope(Group.t()) :: String.t()
  def scope(%Group{key: key}), do: @lead <> key

  @doc """
  The scope a person gives an agent on `group`: `:read`, or `:write`, which names both words, so
  an agent that refreshes with the word it asked for is still given it. A group that only reads
  gives no more than that (`scopes_of/1`).

      OAuth.granted(content, :write) #=> "mcp:content mcp:content:write"
  """
  @spec granted(Group.t(), :read | :write) :: String.t()
  def granted(%Group{} = group, :write), do: group |> scopes_of() |> Enum.join(" ")
  def granted(%Group{} = group, :read), do: scope(group)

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
  The groups of `site_id` a scope string names, each with what it gives, in the scope's order:
  `{:ok, [{%Group{key: "content"}, :read}]}`; `:error` when one of its words names no group of the
  site (`mcp:nope`, another site's MCP, `openid`). Each word is one look-up
  (`MishkaAutomation.Hub.Catalog.group/2`): none for a group in code, one read for a made MCP.
  """
  @spec groups_of(String.t() | nil, String.t()) :: {:ok, [{Group.t(), :read | :write}]} | :error
  def groups_of(scopes, site_id) when is_binary(scopes) do
    scopes
    |> String.split(" ", trim: true)
    |> Enum.reduce_while({:ok, []}, fn word, {:ok, found} ->
      case named(word, site_id) do
        {%Group{}, _given} = one -> {:cont, {:ok, [one | found]}}
        nil -> {:halt, :error}
      end
    end)
    |> case do
      {:ok, found} -> {:ok, found |> Enum.reverse() |> merged()}
      :error -> :error
    end
  end

  def groups_of(_scopes, _site_id), do: {:ok, []}

  # One entry a group, `:write` when any of its words gives it.
  defp merged(found) do
    found
    |> Enum.group_by(&elem(&1, 0).key)
    |> Enum.map(fn {_key, [{group, _given} | _rest] = all} ->
      {group, if(Enum.any?(all, &(elem(&1, 1) == :write)), do: :write, else: :read)}
    end)
    |> Enum.sort_by(fn {group, _given} ->
      Enum.find_index(found, &(elem(&1, 0).key == group.key))
    end)
  end

  defp named(@lead <> rest, site_id) do
    {key, given} =
      case String.split(rest, ":") do
        [key] -> {key, :read}
        [key, "write"] -> {key, :write}
        _other -> {nil, nil}
      end

    case is_binary(key) and Catalog.group(site_id, key) do
      %Group{access: :open} -> nil
      %Group{} = group -> {group, given}
      _none -> nil
    end
  end

  defp named(_word, _site_id), do: nil

  @doc "The ids of every site, from the site cache, for the library's expunger (one pass per site)."
  @spec site_ids() :: [String.t()]
  def site_ids, do: Enum.map(MishkaCmsCore.Runtime.States.SiteState.stream(), & &1.id)
end
