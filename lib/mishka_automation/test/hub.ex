# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hub do
  @moduledoc """
  Signing in to the MCP hub in a test, the way an agent does, in one line each: a key or an OAuth
  token for a person of a test site, and a call to `/mcp/<group>` with it. For Automation's own
  suite and for a project that adds tools or groups to the hub (`"hub:tools"`, `"hub:groups"`)
  and wants to see them called as a real agent calls them.

      defmodule MyShop.HubOrdersTest do
        use MishkaAutomation.ConnCase, async: false

        import MishkaCmsCore.Test.Admin
        import MishkaAutomation.Test.Hub

        setup :serve_localhost!

        test "a buyer's agent lists their own orders", %{site: site} do
          buyer = create_user_with_permissions!([], site_id: site.id)
          open_to_site_users!(site.id, ["account"])

          %{access_token: token} = oauth_sign_in!(buyer, site.id, "account")

          assert {200, %{"tools" => _tools}} =
                   build_conn_for_host() |> call_hub(token, "account", "tools/list") |> hub_answer()
        end
      end

  The site must have Automation installed (`MishkaCmsCore.Install.Extensions.mark_installed!/3`)
  and be served on the request's host (`MishkaCmsCore.Test.Admin.serve_localhost!/1`).

    * `hub_key!/1`: an access key, made through `MishkaAutomation.HubClient`'s own action
      (`MishkaAutomation.Dev.Generator.hub_key/1`), its clear key in `__metadata__.token`, and
      `hub_key_client/1` the client a key signs in as, or nil (a rotated-away key once its time
      passed, or one with a wrong letter);
    * `oauth_client!/2`: an agent registered on a site, as `POST /oauth/register` registers it;
    * `oauth_sign_in!/4`: what the browser sign-in ends with: the person's approval kept, a code
      issued and spent at the token address's own exchange, PKCE included, so the token is the
      one an agent holds (`access_token`, `refresh_token`);
    * `open_to_site_users!/2`: the site lets its users in, to the groups named
      (`MishkaAutomation.Hub.Settings`);
    * `hub_mcp!/1`: an MCP an admin makes on the hub page, its tools picked by name (#188), and
      `hub_mcp_person!/3` a person on its list;
    * `call_hub/5` and `hub_answer/1`: one JSON-RPC message to `/mcp/<group>` and what came back,
      and `stranger_address/1` an address of its own for a caller with no key;
    * `assert_capped/3`, `assert_listed/2` and `refute_listed/2`: what the hub's rules leave a
      caller (`MishkaAutomation.Test.HubLua.caller/3`) on its group, as the door answers it
      (`MishkaAutomation.Hub.Catalog.verdict_of/3` and `for/2`, #193).

  Nothing here waits or sleeps: every helper returns once its rows are written.
  """

  import Plug.Conn, only: [put_req_header: 3]

  alias AshAuthentication.Oauth2Server.{Authorize, PKCE, Token}
  alias MishkaAutomation.Dev.Generator
  import ExUnit.Assertions

  alias MishkaAutomation.Hub.{Caller, Catalog, OAuth, Rule, Settings}
  alias MishkaAutomation.Hub.Rules.Row
  alias MishkaAutomation.HubOAuthClient
  alias MishkaCmsCore.Settings, as: CoreSettings

  @context %{private: %{ash_authentication?: true}}
  @redirect "http://127.0.0.1:33418/callback"

  @doc """
  An access key made through `MishkaAutomation.HubClient :issue` (`:master_issue` for a master
  actor). Takes the generator's input and call options, `actor` and `tenant` among them:

      key = hub_key!(name: "ci", group: "read", actor: admin, tenant: site.id)
      key.__metadata__.token  #=> "mhub_…"

  `rules:` (a list of `MishkaAutomation.Hub.Rule` maps) adds the key's own rules after it is made,
  as `actor` (`MishkaAutomation.Hub.Rules.Row.add/3`).
  """
  @spec hub_key!(keyword()) :: Ash.Resource.Record.t()
  def hub_key!(opts), do: opts |> made(&Generator.hub_key/1, :key)

  @doc """
  The `MishkaAutomation.HubClient` the access key `token` signs in as, through the hub's own key
  sign-in (`MishkaAutomation.Hooks.HubKeySignIn.client/1`), or nil. A revoked or ended client is
  still answered: the door refuses it after (`MishkaAutomation.Hub.Auth`).

      assert %HubClient{id: ^id} = hub_key_client(key.__metadata__.token)
  """
  @spec hub_key_client(String.t()) :: Ash.Resource.Record.t() | nil
  def hub_key_client(token) when is_binary(token),
    do: MishkaAutomation.Hooks.HubKeySignIn.client(token)

  @doc """
  An agent registered on `site_id`, public and PKCE only, going back to `#{@redirect}` unless
  `attrs` names its `redirect_uris`.
  """
  @spec oauth_client!(String.t(), map()) :: Ash.Resource.Record.t()
  def oauth_client!(site_id, attrs \\ %{}) do
    input =
      Map.merge(
        %{
          client_name: "Test agent #{System.unique_integer([:positive])}",
          redirect_uris: [@redirect],
          grant_types: ["authorization_code", "refresh_token"],
          response_types: ["code"],
          token_endpoint_auth_method: "none"
        },
        attrs
      )

    HubOAuthClient
    |> Ash.Changeset.for_create(:register, input, tenant: site_id, context: @context)
    |> Ash.create!()
  end

  @doc """
  Signs `user`'s agent in to `site_id` for the group `group`, as the browser sign-in ends: the
  approval kept, a code issued and exchanged. `opts`:

    * `:scope`: what the agent asked for, `mcp:<group>` unless given (`mcp:<group>:write` to change
      things, which only a master or staff of the site may approve on the consent page);
    * `:client`: the agent, a new `oauth_client!/2` unless given.

  Answers the token response with the agent: `%{access_token:, refresh_token:, client:}`.
  """
  @spec oauth_sign_in!(struct(), String.t(), String.t(), keyword()) :: map()
  def oauth_sign_in!(user, site_id, group, opts \\ []) do
    client = Keyword.get_lazy(opts, :client, fn -> oauth_client!(site_id) end)
    scope = Keyword.get(opts, :scope, "mcp:" <> group)
    verifier = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

    validated = %{
      client: client,
      redirect_uri: hd(client.redirect_uris),
      code_challenge: PKCE.challenge(verifier),
      scope: scope,
      state: nil,
      resource: OAuth.resource_url(%{tenant: site_id})
    }

    Authorize.grant_consent!(OAuth, user, client, scope, tenant: site_id)
    code = Authorize.issue_code!(OAuth, user, validated, tenant: site_id)

    {:ok, response} =
      Token.exchange_authorization_code(
        OAuth,
        %{
          "grant_type" => "authorization_code",
          "code" => code.id,
          "client_id" => client.id,
          "redirect_uri" => validated.redirect_uri,
          "code_verifier" => verifier,
          "resource" => validated.resource
        },
        tenant: site_id
      )

    %{
      access_token: response.access_token,
      refresh_token: response.refresh_token,
      client: client
    }
  end

  @doc """
  Lets the users of `site_id` sign in to the hub, to the groups named (`account` by default) and no
  other group open to site users (`MishkaAutomation.Hub.Settings`). With no group named, the
  switch is on and every group is closed.
  """
  @spec open_to_site_users!(String.t(), [String.t()]) :: :ok
  def open_to_site_users!(site_id, groups \\ ["account"]) do
    {:ok, true} = put(Settings.keys().site_users, true, site_id)

    for key <- Settings.open_keys(),
        do: {:ok, _on} = put(Settings.group_key(key), key in groups, site_id)

    :ok
  end

  @doc "Keeps the site's users out of the hub again (`MishkaAutomation.Hub.Settings`)."
  @spec close_to_site_users!(String.t()) :: :ok
  def close_to_site_users!(site_id) do
    {:ok, false} = put(Settings.keys().site_users, false, site_id)
    :ok
  end

  defp put(key, value, site_id),
    do: CoreSettings.put(key, value, site_id: site_id, category: "automation")

  @doc """
  An MCP made on the hub page (`MishkaAutomation.HubMcp :add`, `:master_add` for a master actor),
  through `MishkaAutomation.Dev.Generator.hub_mcp/1`: read only and for staff unless `reads_only:`
  and `access:` say. Its address is `/mcp/<key>` at once, and a key for it is `hub_key!/1` with
  `group:` its key:

      mcp = hub_mcp!(key: "shop", tools: ["shop.my_orders"], actor: admin, tenant: site.id)
      key = hub_key!(group: mcp.key, actor: admin, tenant: site.id)
      build_conn_for_host() |> call_hub(key.__metadata__.token, "shop", "tools/list")

  `rules:` adds the MCP's own rules after it is made, as `actor`, as `hub_key!/1` does.
  """
  @spec hub_mcp!(keyword()) :: Ash.Resource.Record.t()
  def hub_mcp!(opts), do: opts |> made(&Generator.hub_mcp/1, :mcp)

  defp made(opts, generator, kind) do
    {rules, opts} = Keyword.pop(opts, :rules, [])
    record = opts |> generator.() |> Generator.generate()

    case rules do
      [] ->
        record

      rules ->
        {:ok, _rules} = Row.add(opts[:actor], {kind, record.id}, rules)
        record
    end
  end

  @doc """
  Puts `user` on the list of `mcp`, an MCP of `access: :people` (`MishkaAutomation.HubMcpPerson
  :add`), as `actor` (a holder of the hub's manage area) on the MCP's own site:

      mcp = hub_mcp!(key: "shop", access: :people, tools: ["shop.my_orders"], actor: admin, tenant: site.id)
      hub_mcp_person!(mcp, buyer, actor: admin)
  """
  @spec hub_mcp_person!(struct(), struct(), keyword()) :: Ash.Resource.Record.t()
  def hub_mcp_person!(mcp, user, opts) do
    opts
    |> Keyword.put_new(:tenant, mcp.site_id)
    |> Keyword.merge(mcp_id: mcp.id, user_id: user.id)
    |> Generator.hub_mcp_person()
    |> Generator.generate()
  end

  @doc """
  Posts one JSON-RPC message, `method` with `params`, to `/mcp/<group>` on `conn`'s host, with
  `token` (a key or an OAuth token; nil for none) as its bearer.
  """
  @spec call_hub(Plug.Conn.t(), String.t() | nil, String.t(), String.t(), map()) :: Plug.Conn.t()
  def call_hub(conn, token, group, method, params \\ %{}) do
    body = Jason.encode!(%{"jsonrpc" => "2.0", "id" => 1, "method" => method, "params" => params})

    conn =
      conn
      |> put_req_header("content-type", "application/json")
      |> put_req_header("accept", "application/json, text/event-stream")
      |> put_req_header("mcp-protocol-version", "2025-06-18")

    conn = if token, do: put_req_header(conn, "authorization", "Bearer " <> token), else: conn

    Phoenix.ConnTest.dispatch(conn, endpoint(), :post, "/mcp/" <> group, body)
  end

  @doc """
  The status of a hub answer and its JSON-RPC `result` (decoded from a stream's `data:` line when
  it streamed), or the JSON body of a refusal.
  """
  @spec hub_answer(Plug.Conn.t()) :: {pos_integer(), term()}
  def hub_answer(%Plug.Conn{status: 200, resp_body: body}) do
    json =
      body
      |> String.split("\n")
      |> Enum.find_value(body, fn
        "data: " <> json -> json
        _line -> nil
      end)
      |> Jason.decode!()

    {200, json["result"] || json}
  end

  def hub_answer(%Plug.Conn{status: status, resp_body: body}), do: {status, Jason.decode!(body)}

  @doc """
  An IPv4 address no other call of the node has been given, `first` its first byte: the
  `remote_ip` of a stranger at an open MCP. The door counts each address for a minute
  (`MishkaAutomation.Hub.OpenLimits`) on counters the whole node shares, so a test that calls
  from an address another test already used in that minute starts on that test's hits.

      conn = %{build_conn_for_host() | remote_ip: stranger_address()}
  """
  @spec stranger_address(byte()) :: :inet.ip4_address()
  def stranger_address(first \\ 203) do
    <<b, c, d>> = <<System.unique_integer([:positive, :monotonic])::24>>
    {first, b, c, d}
  end

  defp endpoint, do: Application.fetch_env!(:mishka_cms_core, :endpoint)

  ## What the rules leave

  @doc """
  Asserts the hub's verdict on the tool `name` for `caller` on its group is `cap` (`:alone`,
  `:ask`, `:person` or `:never`) and answers the rule that holds, its `source` among its fields.
  Fails when the group offers the caller no tool of that name at all.

      assert_capped(caller, "shop.refund", :ask)
      #=> %MishkaAutomation.Hub.Rule{cap: :ask, source: :plugin, ...}
  """
  @spec assert_capped(Caller.t(), String.t(), atom()) :: Rule.t()
  def assert_capped(%Caller{} = caller, name, cap) when is_binary(name) and is_atom(cap) do
    verdict =
      case Catalog.verdict_of(caller, caller.group, name) do
        {:ok, _tool, verdict} -> verdict
        {:person, _tool, verdict} -> verdict
        {:hidden, _tool, verdict} -> verdict
        {:error, :not_found} -> flunk("#{name} is no tool the group #{caller.group} offers here")
      end

    assert verdict.cap == cap,
           "#{name} is #{inspect(verdict.cap)} for this caller (a rule of #{inspect(verdict.source)}), not #{inspect(cap)}"

    verdict
  end

  @doc "Asserts `caller` finds the tool `name` on its group: it is listed and may be called."
  @spec assert_listed(Caller.t(), String.t()) :: :ok
  def assert_listed(%Caller{} = caller, name) when is_binary(name) do
    names = listed(caller)
    assert name in names, "#{name} is not listed for this caller; it gets #{inspect(names)}"
    :ok
  end

  @doc "Asserts `caller` does not find the tool `name` on its group, nor may call it."
  @spec refute_listed(Caller.t(), String.t()) :: :ok
  def refute_listed(%Caller{} = caller, name) when is_binary(name) do
    refute name in listed(caller), "#{name} is listed for this caller"
    :ok
  end

  defp listed(caller), do: caller |> Catalog.for(caller.group) |> Enum.map(& &1.name)
end
