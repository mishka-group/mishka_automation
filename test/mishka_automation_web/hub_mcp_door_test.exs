# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubMcpDoorTest do
  @moduledoc """
  The hub's door serves an MCP a site made (#188, stage 2): `/mcp/<key>` lists and calls its picked
  tools for a key made for it, and nothing else: a key of another address or another site is a
  401, a paused or removed MCP a 404. An agent signs in for it through the browser with
  `mcp:<key>` on its own site only, the consent page being the one check of a scope. A request on
  a group in code reads what it read before; on a made MCP one read more.
  """
  # serve_localhost!/1 caches the master site for the whole node, and the tools are global plugins.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaAutomation.Test.Hub

  alias AshAuthentication.Oauth2Server.PKCE
  alias MishkaAutomation.Hub.OAuth
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.HubCall
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  @area "admin:dashboard:automation:project"
  @keys "admin:dashboard:automation:hub:keys"
  @manage "admin:dashboard:automation:hub:manage"
  @picked ["hub_test:project:read", "hub_test:project:create", "hub_test.my_projects"]
  @redirect "http://127.0.0.1:33418/callback"

  setup :serve_localhost!

  setup %{site: site} do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    admin = create_user_with_permissions!([@manage, @keys, @area], site_id: site.id)

    shop =
      hub_mcp!(key: "shop", tools: @picked, reads_only: false, actor: admin, tenant: site.id)

    key = hub_key!(group: "shop", read_only: false, actor: admin, tenant: site.id)
    %{admin: admin, shop: shop, key: key, token: key.__metadata__.token}
  end

  defp list(token, path, host \\ "localhost"),
    do: host |> build_conn_for_host() |> call_hub(token, path, "tools/list") |> hub_answer()

  defp names({200, %{"tools" => tools}}), do: tools |> Enum.map(& &1["name"]) |> Enum.sort()

  defp other_site!(admin_permissions \\ [@manage, @keys, @area]) do
    other = create_site!(host: "other#{System.unique_integer([:positive])}.test", active: true)
    cache_site(other)
    :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")
    {other, create_user_with_permissions!(admin_permissions, site_id: other.id)}
  end

  describe "an address of its own" do
    test "lists the fixed tools and only the picked ones its person may use", ctx do
      assert ctx.token |> list("shop") |> names() ==
               ~w(call_tool decision_add_line decision_status decision_take_back describe_tool find_tools hub_test-my_projects hub_test__project__create hub_test__project__read lua_docs lua_eval)
    end

    test "a call runs through the door, with one log row whose group is the MCP's key", ctx do
      answer =
        build_conn_for_host()
        |> call_hub(ctx.token, "shop", "tools/call", %{
          "name" => "hub_test__project__create",
          "arguments" => %{"input" => %{"name" => "From the shop"}}
        })
        |> hub_answer()

      assert {200, %{"content" => [_text | _rest]}} = answer

      assert [%HubCall{group: "shop", tool: "hub_test:project:create"}] =
               Ash.read!(HubCall, authorize?: false, tenant: ctx.site.id)
    end

    test "a key of another address is 401, both ways", ctx do
      content = hub_key!(group: "content", actor: ctx.admin, tenant: ctx.site.id)

      assert {401, _refused} = list(content.__metadata__.token, "shop")
      assert {401, _refused} = list(ctx.token, "content")
      assert {200, _tools} = list(content.__metadata__.token, "content")
    end

    test "a key of site A's MCP is 401 on site B's MCP of the same key, and reads none of B's tools",
         ctx do
      {other, other_admin} = other_site!()
      hub_mcp!(key: "shop", tools: @picked, actor: other_admin, tenant: other.id)

      {answer, read} =
        MishkaAutomation.Test.Case.queries(fn -> list(ctx.token, "shop", other.host) end)

      assert {401, _refused} = answer
      refute "mishka_automation_hub_servers" in read
      assert {404, _missing} = list(ctx.token, "nope", other.host)
    end

    test "the 401 names the MCP's own scope", _ctx do
      conn = build_conn_for_host() |> call_hub(nil, "shop", "tools/list")

      assert conn.status == 401
      assert [challenge] = Plug.Conn.get_resp_header(conn, "www-authenticate")
      assert challenge =~ ~s(scope="mcp:shop")
    end

    test "a paused MCP is 404, and the same key works again once it is resumed", ctx do
      paused =
        ctx.shop
        |> Ash.Changeset.for_update(:pause, %{}, actor: ctx.admin, tenant: ctx.site.id)
        |> Ash.update!()

      assert {404, _missing} = list(ctx.token, "shop")

      paused
      |> Ash.Changeset.for_update(:resume, %{}, actor: ctx.admin, tenant: ctx.site.id)
      |> Ash.update!()

      assert {200, _tools} = list(ctx.token, "shop")
    end

    test "a deleted MCP restored comes back paused, and its old keys stay revoked once resumed",
         ctx do
      :ok =
        ctx.shop
        |> Ash.Changeset.for_destroy(:remove, %{why: "Closed"},
          actor: ctx.admin,
          tenant: ctx.site.id
        )
        |> Ash.destroy()

      [deleted] =
        Ash.read!(MishkaAutomation.HubMcp,
          action: :archived,
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      assert deleted.archived_at

      restored =
        deleted
        |> Ash.Changeset.for_update(:restore, %{}, actor: ctx.admin, tenant: ctx.site.id)
        |> Ash.update!()

      assert is_nil(restored.archived_at)
      assert %DateTime{} = restored.paused_at
      assert {404, _paused} = list(ctx.token, "shop")

      restored
      |> Ash.Changeset.for_update(:resume, %{}, actor: ctx.admin, tenant: ctx.site.id)
      |> Ash.update!()

      assert {401, _revoked} = list(ctx.token, "shop")
    end

    test "a removed MCP is 404, its keys sign in nowhere and are logged refused, and the log keeps its calls",
         ctx do
      build_conn_for_host()
      |> call_hub(ctx.token, "shop", "tools/call", %{
        "name" => "hub_test__project__read",
        "arguments" => %{}
      })
      |> hub_answer()

      :ok =
        ctx.shop
        |> Ash.Changeset.for_destroy(:remove, %{why: "Closed"},
          actor: ctx.admin,
          tenant: ctx.site.id
        )
        |> Ash.destroy()

      assert {404, _missing} = list(ctx.token, "shop")

      hub_mcp!(key: "shop", tools: @picked, actor: ctx.admin, tenant: ctx.site.id)
      assert {401, _revoked} = list(ctx.token, "shop")

      calls = Ash.read!(HubCall, authorize?: false, tenant: ctx.site.id)

      assert calls |> Enum.map(&{&1.group, &1.outcome, &1.reason}) |> Enum.sort() ==
               [{"shop", :ok, nil}, {"shop", :refused, "revoked"}]
    end
  end

  describe "what one request reads" do
    test "a group in code reads nothing of the made MCPs; a made one reads its row once", ctx do
      dev = hub_key!(group: "dev", read_only: false, actor: ctx.admin, tenant: ctx.site.id)
      list(dev.__metadata__.token, "dev")
      list(ctx.token, "shop")

      {_built_in, built_in} =
        MishkaAutomation.Test.Case.queries(fn -> list(dev.__metadata__.token, "dev") end)

      {_made, made} = MishkaAutomation.Test.Case.queries(fn -> list(ctx.token, "shop") end)

      refute "mishka_automation_hub_mcps" in built_in
      assert Enum.count(made, &(&1 == "mishka_automation_hub_mcps")) == 1
      assert Enum.sort(made -- ["mishka_automation_hub_mcps"]) == Enum.sort(built_in)
    end
  end

  describe "an agent's browser sign-in" do
    defp authorize(scope, site_id, host \\ "localhost") do
      client = oauth_client!(site_id)
      verifier = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

      params = %{
        "response_type" => "code",
        "client_id" => client.id,
        "redirect_uri" => @redirect,
        "code_challenge" => PKCE.challenge(verifier),
        "code_challenge_method" => "S256",
        "scope" => scope,
        "state" => "st",
        "resource" => OAuth.resource_url(%{tenant: site_id})
      }

      {host, client, params}
    end

    defp consent({host, _client, params}, user),
      do:
        host
        |> build_conn_for_host()
        |> log_in(user)
        |> get("/oauth/authorize?" <> URI.encode_query(params))

    defp error_of(conn) do
      [location] = get_resp_header(conn, "location")
      location |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query() |> Map.get("error")
    end

    test "mcp:<key> is asked on its own site and its token works on its address", ctx do
      assert html_response(consent(authorize("mcp:shop", ctx.site.id), ctx.admin), 200) =~
               ~s(data-consent="ask")

      %{access_token: token} = oauth_sign_in!(ctx.admin, ctx.site.id, "shop")
      assert {200, _tools} = list(token, "shop")
      assert {401, _refused} = list(token, "content")
    end

    test "a scope of no group of the site is invalid_scope: another site's MCP, an unknown one, any other word",
         ctx do
      {other, other_admin} = other_site!()

      assert error_of(consent(authorize("mcp:shop", other.id, other.host), other_admin)) ==
               "invalid_scope"

      for scope <- ["mcp:nope", "mcp:shop openid", "mcp:shop mcp:content"] do
        assert error_of(consent(authorize(scope, ctx.site.id), ctx.admin)) == "invalid_scope"
      end
    end

    test "mcp:<key>:write on a read-only MCP gives a token that still changes nothing", ctx do
      hub_mcp!(key: "reads", tools: @picked, actor: ctx.admin, tenant: ctx.site.id)

      assert html_response(consent(authorize("mcp:reads:write", ctx.site.id), ctx.admin), 200)

      %{access_token: token} =
        oauth_sign_in!(ctx.admin, ctx.site.id, "reads", scope: "mcp:reads:write")

      names = token |> list("reads") |> names()
      assert "hub_test__project__read" in names
      refute "hub_test__project__create" in names
    end
  end

  describe "the metadata" do
    test "the MCP's resource answers its two scopes on its own site, 404 on another", _ctx do
      assert %{"scopes_supported" => ["mcp:shop", "mcp:shop:write"]} =
               build_conn_for_host()
               |> get("/.well-known/oauth-protected-resource/mcp/shop")
               |> json_response(200)

      {other, _admin} = other_site!()

      assert other.host
             |> build_conn_for_host()
             |> get("/.well-known/oauth-protected-resource/mcp/shop")
             |> response(404)
    end

    test "one group's document holds only that group's scopes, so a client asks for one group",
         _ctx do
      document =
        build_conn_for_host()
        |> get("/.well-known/oauth-protected-resource/mcp/content")
        |> json_response(200)

      assert document["scopes_supported"] == ["mcp:content", "mcp:content:write"]
    end

    test "both documents name the groups in code; a made MCP's own address names its scope",
         _ctx do
      {other, _admin} = other_site!()

      for path <- [
            "/.well-known/oauth-protected-resource/mcp",
            "/.well-known/oauth-authorization-server"
          ] do
        here = build_conn_for_host() |> get(path) |> json_response(200)
        there = other.host |> build_conn_for_host() |> get(path) |> json_response(200)

        assert "mcp:content" in here["scopes_supported"]
        assert here["scopes_supported"] == there["scopes_supported"]
        refute Enum.any?(here["scopes_supported"], &(&1 =~ "shop"))
      end

      own =
        build_conn_for_host()
        |> get("/.well-known/oauth-protected-resource/mcp/shop")
        |> json_response(200)

      assert "mcp:shop" in own["scopes_supported"]
      door = build_conn_for_host() |> post("/mcp/shop", %{})
      assert door.status == 401
      assert [asks] = get_resp_header(door, "www-authenticate")
      assert asks =~ "mcp:shop"
    end
  end

  test "the key form offers a made MCP only on its own site", ctx do
    {other, _admin} = other_site!()

    here = Enum.map(Facts.group_options(ctx.site.id, nil), & &1[:value])
    there = Enum.map(Facts.group_options(other.id, nil), & &1[:value])

    assert "shop" in here and "content" in here
    refute "shop" in there
    assert "content" in there
    refute "shop" in Enum.map(Facts.group_options(nil, nil), & &1[:value])
  end
end
