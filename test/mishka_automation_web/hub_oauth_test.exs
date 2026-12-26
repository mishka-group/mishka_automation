# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubOAuthTest do
  @moduledoc """
  The MCP hub's OAuth sign-in (#175), as an agent and its person walk it: the agent registers,
  its person signs in and approves it on the consent page, the agent spends its code with its
  PKCE verifier for tokens and calls its group. Every way off that road is refused: no PKCE, an
  address the agent never registered, a scope that names no group or more than one, a person of another site or without the group, registration closed, a
  token of another site, of another group, expired, revoked, or of a family a reused refresh token
  ended.
  """
  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaAutomation.Test.Hub
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias AshAuthentication.Oauth2Server.{Jwt, PKCE}
  alias MishkaAutomation.Hub.{OAuth, Rules, Settings, SignIns}
  alias MishkaAutomation.Hub.OAuth.Request
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.HubClient
  alias MishkaAutomation.Settings.Store
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Settings, as: CoreSettings

  @staff ["admin:dashboard:automation:project", "admin:dashboard:automation:hub:keys"]
  @redirect "http://127.0.0.1:33418/callback"
  @change %{"may" => "change"}

  setup :serve_localhost!

  setup %{site: site} do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    %{staff: create_user_with_permissions!(@staff, site_id: site.id)}
  end

  defp authorize_params(client, site_id, overrides \\ %{}) do
    verifier = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

    params =
      Map.merge(
        %{
          "response_type" => "code",
          "client_id" => client_id(client),
          "redirect_uri" => @redirect,
          "code_challenge" => PKCE.challenge(verifier),
          "code_challenge_method" => "S256",
          "scope" => "mcp:dev",
          "state" => "st-#{System.unique_integer([:positive])}",
          "resource" => OAuth.resource_url(%{tenant: site_id})
        },
        overrides
      )

    {params, verifier}
  end

  defp client_id(%{"client_id" => id}), do: id
  defp client_id(%{id: id}), do: id

  defp consent_page(conn, params), do: get(conn, "/oauth/authorize?" <> URI.encode_query(params))

  defp sealed(html) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query("input[name=consent_request]")
    |> LazyHTML.attribute("value")
    |> hd()
  end

  defp answered(user, params, action, may \\ %{}) do
    page = build_conn_for_host() |> log_in(user) |> consent_page(params)
    assert html_response(page, 200) =~ ~s(data-consent="ask")

    build_conn_for_host()
    |> log_in(user)
    |> post(
      "/oauth/authorize",
      Map.merge(%{"consent_request" => sealed(page.resp_body), "action" => action}, may)
    )
  end

  # What a page names: the tools of its list `of` ("tools" it reads with, "changes").
  defp listed(html, of) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query("[data-consent=#{of}] [data-consent=tool]")
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end

  defp picked(html) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query("[data-consent=may] input[name=may][checked]")
    |> LazyHTML.attribute("value")
  end

  # The hub's test tools: some that read, some that change something.
  defp test_tools!(_ctx) do
    :ok =
      plug_in(MishkaCmsCore.Agent.Operation.event(), MishkaAutomation.Test.Hooks.HubOperations)

    :ok = plug_in("hub:tools", MishkaAutomation.Test.Hooks.HubTools)
  end

  defp back_query(conn) do
    [location] = get_resp_header(conn, "location")
    assert String.starts_with?(location, @redirect)
    location |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
  end

  defp tokens(code, verifier, client, site_id) do
    build_conn_for_host()
    |> post("/oauth/token", %{
      "grant_type" => "authorization_code",
      "code" => code,
      "client_id" => client_id(client),
      "redirect_uri" => @redirect,
      "code_verifier" => verifier,
      "resource" => OAuth.resource_url(%{tenant: site_id})
    })
  end

  defp refresh(refresh_token, client, host \\ "localhost") do
    host
    |> build_conn_for_host()
    |> post("/oauth/token", %{
      "grant_type" => "refresh_token",
      "refresh_token" => refresh_token,
      "client_id" => client_id(client)
    })
  end

  defp list(token, group \\ "dev", host \\ "localhost"),
    do: host |> build_conn_for_host() |> call_hub(token, group, "tools/list") |> hub_answer()

  defp agents(site_id),
    do:
      Ash.read!(HubClient, authorize?: false, tenant: site_id)
      |> Enum.filter(&(&1.kind == :agent))

  test "an agent registers, its person approves it, and it calls its group as that person", ctx do
    CoreSettings.put(Settings.keys().registration, true, site_id: ctx.site.id)

    registered =
      build_conn_for_host()
      |> post("/oauth/register", %{
        "client_name" => "Claude Code",
        "redirect_uris" => [@redirect],
        "grant_types" => ["authorization_code", "refresh_token"]
      })
      |> json_response(201)

    {params, verifier} = authorize_params(registered, ctx.site.id)

    assert [sign_in] =
             build_conn_for_host() |> consent_page(params) |> get_resp_header("location")

    assert String.starts_with?(sign_in, "/auth")

    approved = answered(ctx.staff, params, "approve")
    assert %{"code" => code, "iss" => iss, "state" => state} = back_query(approved)
    assert state == params["state"]
    assert iss == OAuth.issuer_url(%{tenant: ctx.site.id})

    assert %{"access_token" => access, "refresh_token" => _refresh, "token_type" => "Bearer"} =
             code |> tokens(verifier, registered, ctx.site.id) |> json_response(200)

    assert {200, %{"tools" => [_ | _]}} = list(access)
    assert {200, _again} = list(access)

    assert [%{name: "Claude Code", group: "dev", read_only: true} = agent] = agents(ctx.site.id)
    assert agent.user_id == ctx.staff.id

    assert {400, %{"error" => "invalid_grant"}} =
             code
             |> tokens(verifier, registered, ctx.site.id)
             |> then(&{&1.status, Jason.decode!(&1.resp_body)})
  end

  describe "strict parameters" do
    @describetag :capture_log

    test "a registration with a wrong type or too many addresses is invalid_client_metadata, and none is made",
         ctx do
      CoreSettings.put(Settings.keys().registration, true, site_id: ctx.site.id)

      for {body, named} <- [
            {%{"client_name" => %{"x" => 1}, "redirect_uris" => [@redirect]}, "client_name"},
            {%{"redirect_uris" => List.duplicate(@redirect, 11)}, "redirect_uris"},
            {%{"client_name" => String.duplicate("n", 201), "redirect_uris" => [@redirect]},
             "client_name"},
            {%{"redirect_uris" => [@redirect], "grant_types" => "authorization_code"},
             "grant_types"}
          ] do
        conn = build_conn_for_host() |> post("/oauth/register", body)

        assert %{"error" => "invalid_client_metadata", "error_description" => said} =
                 json_response(conn, 400)

        assert said =~ named
      end

      assert agents(ctx.site.id) == []

      assert %{"client_id" => _id} =
               build_conn_for_host()
               |> post("/oauth/register", %{
                 "client_name" => "Claude Code",
                 "redirect_uris" => [@redirect],
                 "software_statement_unknown" => "passes, RFC 7591 asks to ignore it"
               })
               |> json_response(201)
    end

    test "a token request with a code that is not text or a short verifier is invalid_request",
         ctx do
      client = oauth_client!(ctx.site.id)

      for {params, named} <- [
            {%{"code" => %{"a" => "b"}}, "code"},
            {%{"code" => "c", "code_verifier" => "short"}, "code_verifier"},
            {%{"code" => "c", "resource" => String.duplicate("r", 2049)}, "resource"}
          ] do
        body =
          Map.merge(
            %{
              "grant_type" => "authorization_code",
              "client_id" => client_id(client),
              "redirect_uri" => @redirect
            },
            params
          )

        assert %{"error" => "invalid_request", "error_description" => said} =
                 build_conn_for_host() |> post("/oauth/token", body) |> json_response(400)

        assert said =~ named
      end
    end

    test "the consent page refuses a parameter of the wrong type or length, and takes one it does not read",
         ctx do
      {params, _verifier} = authorize_params(oauth_client!(ctx.site.id), ctx.site.id)

      conn =
        build_conn_for_host()
        |> consent_page(Map.put(params, "state", String.duplicate("s", 2049)))

      assert html_response(conn, 400) =~ "state"

      assert [_sign_in] =
               build_conn_for_host()
               |> consent_page(Map.put(params, "prompt", "consent"))
               |> get_resp_header("location")
    end
  end

  test "the addresses that take a token, a code or a tool's arguments write no line of them" do
    quiet =
      for {:post, path, _controller, _action, opts} <- MishkaAutomationWeb.Routes.routes(:api),
          opts[:log] == false,
          do: path

    assert Enum.all?(["/mcp/:group", "/oauth/token", "/oauth/revoke"], &(&1 in quiet))
  end

  describe "calls a minute from one address" do
    setup do
      before = Application.get_env(:mishka_automation, Request)
      Application.put_env(:mishka_automation, Request, authorize_a_minute: 3, token_a_minute: 3)

      on_exit(fn ->
        if before,
          do: Application.put_env(:mishka_automation, Request, before),
          else: Application.delete_env(:mishka_automation, Request)
      end)
    end

    defp from(ip), do: %{build_conn_for_host() | remote_ip: ip}

    defp token_from(ip, client),
      do:
        ip
        |> from()
        |> post("/oauth/token", %{
          "grant_type" => "authorization_code",
          "code" => "nope",
          "client_id" => client_id(client)
        })

    test "the token address answers 429 with the time to wait past its calls; another address still passes",
         ctx do
      client = oauth_client!(ctx.site.id)
      ip = stranger_address()

      for _try <- 1..Request.a_minute(:token),
          do: refute(token_from(ip, client).status == 429)

      conn = token_from(ip, client)
      assert %{"error" => "slow_down"} = json_response(conn, 429)
      assert [seconds] = get_resp_header(conn, "retry-after")
      assert String.to_integer(seconds) in 1..60
      refute token_from(stranger_address(), client).status == 429
    end

    test "a token taken back counts with the token address", ctx do
      client = oauth_client!(ctx.site.id)
      back = %{"token" => "nope", "client_id" => client_id(client)}
      ip = stranger_address()

      for _try <- 1..Request.a_minute(:token),
          do: refute((ip |> from() |> post("/oauth/revoke", back)).status == 429)

      assert %{"error" => "slow_down"} =
               ip |> from() |> post("/oauth/revoke", back) |> json_response(429)

      assert token_from(ip, client).status == 429
      refute (stranger_address() |> from() |> post("/oauth/revoke", back)).status == 429
    end

    test "the consent page answers 429 past its asks, its answer too; another address still passes",
         ctx do
      client = oauth_client!(ctx.site.id)
      {params, _verifier} = authorize_params(client, ctx.site.id)
      ip = stranger_address()

      for _try <- 1..Request.a_minute(:authorize),
          do:
            assert(
              ip
              |> from()
              |> log_in(ctx.staff)
              |> consent_page(params)
              |> html_response(200)
            )

      page = ip |> from() |> log_in(ctx.staff) |> consent_page(params)
      assert html_response(page, 429) =~ "Too many"
      assert [_seconds] = get_resp_header(page, "retry-after")

      answer =
        ip
        |> from()
        |> log_in(ctx.staff)
        |> post("/oauth/authorize", %{"consent_request" => "x", "action" => "deny"})

      assert answer.status == 429

      assert stranger_address()
             |> from()
             |> log_in(ctx.staff)
             |> consent_page(params)
             |> html_response(200)
    end
  end

  test "the consent page lets its form send to the agent's address, and the rest of the policy stays",
       ctx do
    client = oauth_client!(ctx.site.id)
    {params, _verifier} = authorize_params(client, ctx.site.id)
    %URI{scheme: scheme, host: host, port: port} = URI.parse(@redirect)

    page =
      build_conn_for_host()
      |> log_in(ctx.staff)
      |> put_resp_header("content-security-policy", "default-src 'self'; form-action 'self'")
      |> consent_page(params)

    assert html_response(page, 200)

    assert get_resp_header(page, "content-security-policy") == [
             "default-src 'self'; form-action 'self' #{scheme}://#{host}:#{port}"
           ]
  end

  test "the consent page writes the agent's name on one line, at most 80 letters of it", ctx do
    name = "Claude\u202E\u061C\nCode" <> String.duplicate("x", 150)
    client = oauth_client!(ctx.site.id, %{client_name: name})
    {params, _verifier} = authorize_params(client, ctx.site.id)

    page =
      build_conn_for_host() |> log_in(ctx.staff) |> consent_page(params) |> html_response(200)

    assert unmarked(page) =~ "Allow Claude Code" <> String.duplicate("x", 69) <> " to act as you?"
  end

  test "denying sends the agent back with access_denied and no code", ctx do
    {params, _verifier} = authorize_params(oauth_client!(ctx.site.id), ctx.site.id)

    assert %{"error" => "access_denied"} = back_query(answered(ctx.staff, params, "deny"))
    refute Map.has_key?(back_query(answered(ctx.staff, params, "deny")), "code")
  end

  test "no PKCE goes back with invalid_request; an unregistered address is a page here", ctx do
    client = oauth_client!(ctx.site.id)
    signed_in = log_in(build_conn_for_host(), ctx.staff)

    {no_pkce, _verifier} = authorize_params(client, ctx.site.id, %{"code_challenge" => ""})
    assert %{"error" => "invalid_request"} = back_query(consent_page(signed_in, no_pkce))

    {elsewhere, _verifier} =
      authorize_params(client, ctx.site.id, %{"redirect_uri" => "https://evil.example/cb"})

    page = consent_page(signed_in, elsewhere)
    assert html_response(page, 400) =~ ~s(data-consent="refused")
    assert get_resp_header(page, "location") == []
  end

  test "a scope must name one group, and a master or staff of the site may let an agent change things",
       ctx do
    client = oauth_client!(ctx.site.id)
    signed_in = log_in(build_conn_for_host(), ctx.staff)

    {params, _verifier} = authorize_params(client, ctx.site.id, %{"scope" => "mcp:dev mcp:read"})
    assert %{"error" => "invalid_scope"} = back_query(consent_page(signed_in, params))

    {params, verifier} = authorize_params(client, ctx.site.id, %{"scope" => "mcp:dev:write"})
    page = consent_page(signed_in, params)
    html = html_response(page, 200)

    assert unmarked(html) =~ "It never gets more than you hold."
    assert unmarked(html) =~ "A tool this site set to Ask first waits for a person."
    refute unmarked(html) =~ "asks you before a tool that changes something"

    %{"code" => code} = back_query(answered(ctx.staff, params, "approve", @change))

    %{"access_token" => access} =
      code |> tokens(verifier, client, ctx.site.id) |> json_response(200)

    assert {200, _tools} = list(access)
    assert [%{read_only: false, user_id: staff_id}] = agents(ctx.site.id)
    assert staff_id == ctx.staff.id

    master = create_user_with_permissions!(["*"])
    other_client = oauth_client!(ctx.site.id)

    {params, verifier} =
      authorize_params(other_client, ctx.site.id, %{"scope" => "mcp:dev:write"})

    %{"code" => code} = back_query(answered(master, params, "approve", @change))

    %{"access_token" => access} =
      code |> tokens(verifier, other_client, ctx.site.id) |> json_response(200)

    assert {200, _tools} = list(access)
    assert Enum.any?(agents(ctx.site.id), &(&1.user_id == master.id and not &1.read_only))
  end

  test "a token of the same sign-in that only reads changes nothing", ctx do
    client = oauth_client!(ctx.site.id)

    {params, verifier} =
      authorize_params(client, ctx.site.id, %{"scope" => "mcp:dev mcp:dev:write"})

    %{"code" => code} = back_query(answered(ctx.staff, params, "approve", @change))

    %{"access_token" => access, "refresh_token" => refresh} =
      code |> tokens(verifier, client, ctx.site.id) |> json_response(200)

    assert %{read_only: false} = signed_in_as(access, ctx.site)

    %{"access_token" => narrow} =
      "localhost"
      |> build_conn_for_host()
      |> post("/oauth/token", %{
        "grant_type" => "refresh_token",
        "refresh_token" => refresh,
        "client_id" => client_id(client),
        "scope" => "mcp:dev"
      })
      |> json_response(200)

    assert %{read_only: true} = signed_in_as(narrow, ctx.site)
  end

  describe "only read, or change things too" do
    setup :test_tools!

    # An agent may ask for `mcp:<group>` alone, whatever its person wants.
    defp asks_to_read(ctx) do
      client = oauth_client!(ctx.site.id)
      {params, verifier} = authorize_params(client, ctx.site.id)
      {client, params, verifier}
    end

    defp given({client, params, verifier}, user, site, may) do
      %{"code" => code} = back_query(answered(user, params, "approve", may))

      assert %{"access_token" => access, "scope" => scope} =
               code |> tokens(verifier, client, site.id) |> json_response(200)

      {scope, signed_in_as(access, site)}
    end

    test "staff and a master pick on the page, only read picked already, and the token says what they gave",
         ctx do
      for user <- [ctx.staff, create_user_with_permissions!(["*"])] do
        {_client, params, _verifier} = asks_to_read(ctx)

        html =
          build_conn_for_host() |> log_in(user) |> consent_page(params) |> html_response(200)

        assert picked(html) == ["read"]
        assert "automation:project:list" in listed(html, "tools")
        assert "hub_test:project:create" in listed(html, "changes")
        refute "hub_test:project:create" in listed(html, "tools")

        assert {"mcp:dev", %{read_only: true}} =
                 given(asks_to_read(ctx), user, ctx.site, %{"may" => "read"})

        assert {"mcp:dev mcp:dev:write", %{read_only: false}} =
                 given(asks_to_read(ctx), user, ctx.site, @change)
      end
    end

    test "an answer that picks nothing, or something else, only reads, whatever the agent asked",
         ctx do
      for may <- [%{}, %{"may" => "all"}, %{"may" => ["change"]}, %{"may" => %{"x" => "change"}}] do
        client = oauth_client!(ctx.site.id)

        {params, verifier} =
          authorize_params(client, ctx.site.id, %{"scope" => "mcp:dev mcp:dev:write"})

        assert {"mcp:dev", %{read_only: true}} =
                 given({client, params, verifier}, ctx.staff, ctx.site, may)
      end
    end

    test "a site user has no choice, and an answer that says change is given nothing", ctx do
      :ok = open_to_site_users!(ctx.site.id)
      member = create_user_with_permissions!([], site_id: ctx.site.id)

      {params, _verifier} =
        authorize_params(oauth_client!(ctx.site.id), ctx.site.id, %{"scope" => "mcp:account"})

      html =
        build_conn_for_host() |> log_in(member) |> consent_page(params) |> html_response(200)

      assert picked(html) == []
      assert listed(html, "changes") == []

      %{"code" => code} = back_query(answered(member, params, "approve", @change))
      assert scope_of(code, ctx.site) == "mcp:account"
    end

    test "a site user on an MCP that changes things gives no more than reading", ctx do
      :ok = open_to_site_users!(ctx.site.id, [])
      member = create_user_with_permissions!([], site_id: ctx.site.id)

      hub_mcp!(
        key: "shop",
        tools: ["hub_test:project:read", "hub_test:project:create"],
        access: :everyone,
        reads_only: false,
        actor: create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id),
        tenant: ctx.site.id
      )

      {params, _verifier} =
        authorize_params(oauth_client!(ctx.site.id), ctx.site.id, %{"scope" => "mcp:shop"})

      for may <- [@change, %{}] do
        assert %{"code" => code} = back_query(answered(member, params, "approve", may))
        assert scope_of(code, ctx.site) == "mcp:shop"
      end
    end

    test "staff with no tool that changes give only reading, and it stays so when they get one",
         ctx do
      admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)

      hub_mcp!(
        key: "shop",
        tools: ["hub_test.my_projects", "hub_test:project:create"],
        reads_only: false,
        actor: admin,
        tenant: ctx.site.id
      )

      person = create_user_with_permissions!(["admin:dashboard:blog:post"], site_id: ctx.site.id)
      client = oauth_client!(ctx.site.id)

      {params, verifier} =
        authorize_params(client, ctx.site.id, %{"scope" => "mcp:shop mcp:shop:write"})

      html =
        build_conn_for_host() |> log_in(person) |> consent_page(params) |> html_response(200)

      assert picked(html) == []
      assert listed(html, "changes") == []

      %{"code" => code} = back_query(answered(person, params, "approve", @change))

      assert %{"access_token" => access, "scope" => "mcp:shop"} =
               code |> tokens(verifier, client, ctx.site.id) |> json_response(200)

      grant_permissions!(person, ctx.staff)

      assert {200, %{"tools" => tools}} =
               build_conn_for_host() |> call_hub(access, "shop", "tools/list") |> hub_answer()

      refute Enum.any?(tools, &(&1["name"] =~ "project__create"))
      assert [%{read_only: true}] = agents(ctx.site.id)
    end

    # Gives `person` the permissions `from` holds.
    defp grant_permissions!(person, from) do
      ids =
        from
        |> Ash.load!(:permissions, authorize?: false)
        |> then(&Enum.map(&1.permissions, fn p -> p.id end))

      person
      |> Ash.Changeset.for_update(:assign_permissions, %{permission_ids: ids},
        authorize?: false,
        tenant: person.site_id
      )
      |> Ash.update!()
    end

    test "staff who are staff no more when they answer give nothing that changes", ctx do
      person = create_user_with_permissions!(@staff, site_id: ctx.site.id)
      {_client, params, _verifier} = asks_to_read(ctx)
      page = build_conn_for_host() |> log_in(person) |> consent_page(params)
      assert picked(html_response(page, 200)) == ["read"]

      person
      |> Ash.Changeset.for_update(:assign_permissions, %{permission_ids: []},
        authorize?: false,
        tenant: ctx.site.id
      )
      |> Ash.update!()

      answer =
        build_conn_for_host()
        |> log_in(person)
        |> post(
          "/oauth/authorize",
          Map.merge(
            %{"consent_request" => sealed(page.resp_body), "action" => "approve"},
            @change
          )
        )

      refute Map.has_key?(back_query(answer), "code")
    end

    defp scope_of(code, site) do
      MishkaAutomation.HubOAuthCode
      |> Ash.get!(code, tenant: site.id, authorize?: false)
      |> Map.fetch!(:scope)
    end
  end

  describe "the tools the page names" do
    setup :test_tools!

    defp page_for(ctx, person, scope) do
      {params, _verifier} =
        authorize_params(oauth_client!(ctx.site.id), ctx.site.id, %{"scope" => scope})

      build_conn_for_host() |> log_in(person) |> consent_page(params) |> html_response(200)
    end

    defp shop!(ctx, tools) do
      admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)

      hub_mcp!(key: "shop", tools: tools, reads_only: false, actor: admin, tenant: ctx.site.id)
      admin
    end

    defp why_none(html) do
      html
      |> LazyHTML.from_document()
      |> LazyHTML.query("[data-consent=none]")
      |> LazyHTML.text()
      |> unmarked()
    end

    defp answers(html) do
      html
      |> LazyHTML.from_document()
      |> LazyHTML.query("button[name=action]")
      |> LazyHTML.attribute("value")
    end

    test "are the ones this person may use, not all their group has", ctx do
      accounts = create_user_with_permissions!(["admin:dashboard:user"], site_id: ctx.site.id)
      master = create_user_with_permissions!(["*"])

      refute "accounts:user:users" in listed(page_for(ctx, ctx.staff, "mcp:all"), "tools")
      assert "accounts:user:users" in listed(page_for(ctx, accounts, "mcp:all"), "tools")
      assert "accounts:user:users" in listed(page_for(ctx, master, "mcp:all"), "tools")
    end

    test "none for want of a right: the page says so, and cannot be allowed", ctx do
      shop!(ctx, ["hub_test:project:read", "hub_test:project:create"])
      person = create_user_with_permissions!(["admin:dashboard:blog:post"], site_id: ctx.site.id)

      html = page_for(ctx, person, "mcp:shop")
      assert why_none(html) =~ "your account may use no tool here"
      assert answers(html) == ["deny"]

      other = page_for(ctx, ctx.staff, "mcp:shop")
      assert why_none(other) == ""
      assert answers(other) == ["deny", "approve"]
    end

    test "none by the site's rules or the Library is said as that", ctx do
      admin = shop!(ctx, ["hub_test:project:create"])

      {:ok, rule} =
        Rules.add(admin, ctx.site.id, %{tool: "hub_test:project:create", cap: :never})

      html = page_for(ctx, ctx.staff, "mcp:shop")
      assert why_none(html) =~ "the rules and settings of this site"
      assert answers(html) == ["deny"]

      :ok = Rules.remove(admin, ctx.site.id, rule.id, "it may again")

      {:ok, _off} =
        Store.put(admin, ctx.site.id, "automation.tools.off", %{"hub_test:project:create" => true})

      html = page_for(ctx, ctx.staff, "mcp:shop")
      assert why_none(html) =~ "the rules and settings of this site"
      assert answers(html) == ["deny"]
    end
  end

  describe "an agent that signs itself out" do
    defp give_back(token, client, host \\ "localhost"),
      do:
        host
        |> build_conn_for_host()
        |> post("/oauth/revoke", %{"token" => token, "client_id" => client_id(client)})

    test "is ended in the hub too, says who ended it, and a new sign-in is another client",
         ctx do
      %{access_token: access, refresh_token: refresh_token, client: client} =
        oauth_sign_in!(ctx.staff, ctx.site.id, "dev")

      %{access_token: other} = oauth_sign_in!(ctx.staff, ctx.site.id, "dev", client: client)
      assert {200, _tools} = list(access)
      assert {200, _tools} = list(other)
      assert [_one, _two] = agents(ctx.site.id)

      assert response(give_back(refresh_token, client), 200)

      assert [ended] = Enum.filter(agents(ctx.site.id), & &1.revoked_at)
      assert SignIns.by_agent?(ended)
      assert unmarked(ended.revoked_why) == "Signed out by the agent"

      assert {401, _refused} = list(access)
      assert refresh(refresh_token, client).status == 400

      assert %{revoked_at: %DateTime{}} =
               Ash.reload!(ended, tenant: ctx.site.id, authorize?: false)

      assert {200, _tools} = list(other)

      %{access_token: again} = oauth_sign_in!(ctx.staff, ctx.site.id, "dev", client: client)
      assert {200, _tools} = list(again)
      assert [_ended] = Enum.filter(agents(ctx.site.id), & &1.revoked_at)
      assert length(agents(ctx.site.id)) == 3
    end

    test "before its first call leaves no client, and its token makes none", ctx do
      %{access_token: access, refresh_token: refresh_token, client: client} =
        oauth_sign_in!(ctx.staff, ctx.site.id, "dev")

      assert response(give_back(refresh_token, client), 200)
      assert {401, _refused} = list(access)
      assert agents(ctx.site.id) == []
    end

    test "a token sent to another site's address ends nothing", ctx do
      %{access_token: access, refresh_token: refresh_token, client: client} =
        oauth_sign_in!(ctx.staff, ctx.site.id, "dev")

      assert {200, _tools} = list(access)

      other = create_site!(host: "other#{System.unique_integer([:positive])}.test", active: true)
      cache_site(other)
      :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

      give_back(refresh_token, client, other.host)
      assert {200, _tools} = list(access)
      assert [%{revoked_at: nil}] = agents(ctx.site.id)
    end

    test "one an admin ended keeps the admin's reason", ctx do
      %{access_token: access, refresh_token: refresh_token, client: client} =
        oauth_sign_in!(ctx.staff, ctx.site.id, "dev")

      assert {200, _tools} = list(access)
      [agent] = agents(ctx.site.id)

      agent
      |> Ash.Changeset.for_update(:revoke, %{why: "lost laptop"},
        actor: ctx.staff,
        tenant: ctx.site.id
      )
      |> Ash.update!()

      give_back(refresh_token, client)
      assert [%{revoked_why: "lost laptop"} = ended] = agents(ctx.site.id)
      refute SignIns.by_agent?(ended)
    end
  end

  defp signed_in_as(token, site) do
    group = MishkaAutomation.Hub.Catalog.group(site.id, "dev")
    data = %{token: token, site_id: site.id, group: group, client: nil}
    {:reply, :halt, %{client: client}} = MishkaAutomation.Hooks.HubOAuthSignIn.call(data)
    client
  end

  test "a site user is asked whichever scope the agent wants, and their agent only ever reads",
       ctx do
    :ok = open_to_site_users!(ctx.site.id)
    member = create_user_with_permissions!([], site_id: ctx.site.id)
    client = oauth_client!(ctx.site.id)
    signed_in = log_in(build_conn_for_host(), member)

    for scope <- ["mcp:account", "mcp:account:write", "mcp:account mcp:account:write"],
        may <- [%{}, @change] do
      {params, _verifier} = authorize_params(client, ctx.site.id, %{"scope" => scope})
      html = signed_in |> consent_page(params) |> html_response(200)
      assert picked(html) == []
      assert unmarked(html) =~ "only read"

      assert %{"code" => code} = back_query(answered(member, params, "approve", may))
      assert scope_of(code, ctx.site) == "mcp:account"
    end

    {params, _verifier} =
      authorize_params(client, ctx.site.id, %{"scope" => "mcp:account:write mcp:dev:write"})

    assert %{"error" => "invalid_scope"} = back_query(consent_page(signed_in, params))
  end

  test "a person without the group, or of another site, cannot approve it", ctx do
    client = oauth_client!(ctx.site.id)
    member = create_user_with_permissions!([], site_id: ctx.site.id)
    {params, _verifier} = authorize_params(client, ctx.site.id)

    assert %{"error" => "access_denied"} =
             back_query(consent_page(log_in(build_conn_for_host(), member), params))

    other = create_site!(host: "other#{System.unique_integer([:positive])}.test", active: true)
    stranger = create_user_with_permissions!(@staff, site_id: other.id)
    page = consent_page(log_in(build_conn_for_host(), stranger), params)

    refute page.status == 200
    refute Map.has_key?(back_query_or_empty(page), "code")
  end

  test "registration is closed until the site opens it, and the metadata says so", ctx do
    body = %{"client_name" => "x", "redirect_uris" => [@redirect]}

    assert build_conn_for_host() |> post("/oauth/register", body) |> response(404)

    refute build_conn_for_host()
           |> get("/.well-known/oauth-authorization-server")
           |> json_response(200)
           |> Map.has_key?("registration_endpoint")

    CoreSettings.put(Settings.keys().registration, true, site_id: ctx.site.id)

    assert %{"registration_endpoint" => registration} =
             build_conn_for_host()
             |> get("/.well-known/oauth-authorization-server")
             |> json_response(200)

    assert registration == OAuth.issuer_url(%{tenant: ctx.site.id}) <> "/oauth/register"
  end

  test "a token of another site, of another group or expired is 401", ctx do
    %{access_token: access} = oauth_sign_in!(ctx.staff, ctx.site.id, "dev")

    other = create_site!(host: "other#{System.unique_integer([:positive])}.test", active: true)
    cache_site(other)
    :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

    assert {401, _refused} = list(access, "dev", other.host)
    assert {401, _refused} = list(access, "read")

    {:ok, expired, _claims} =
      Jwt.mint(OAuth,
        sub: ctx.staff.id,
        client_id: "x",
        scope: "mcp:dev",
        tenant: ctx.site.id,
        ttl: -120
      )

    assert {401, _refused} = list(expired)
    assert {200, _tools} = list(access)
  end

  # Every site signs its tokens with one shared key (the library reads the signing secret with no
  # tenant), so a signature proves nothing about the site: the tenant claim and the person do.
  test "a token signed with the shared key works on no site but its own", ctx do
    %{access_token: access} = oauth_sign_in!(ctx.staff, ctx.site.id, "dev")
    assert {:ok, %{"tenant" => tenant}} = Jwt.verify(OAuth, access)
    assert tenant == ctx.site.id

    other = create_site!(host: "other#{System.unique_integer([:positive])}.test", active: true)
    cache_site(other)
    :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

    assert {401, _refused} = list(access, "dev", other.host)

    {:ok, for_other, _claims} =
      Jwt.mint(OAuth,
        sub: ctx.staff.id,
        client_id: "x",
        scope: "mcp:dev",
        tenant: other.id
      )

    assert {:ok, _claims} = Jwt.verify(OAuth, for_other)
    assert {401, _refused} = list(for_other, "dev", other.host)
    assert {401, _refused} = list(for_other)
    assert agents(other.id) == []
    assert {200, _tools} = list(access)
  end

  test "revoking an agent stops its token at once and its refresh token too", ctx do
    %{access_token: access, refresh_token: refresh_token, client: client} =
      oauth_sign_in!(ctx.staff, ctx.site.id, "dev")

    assert {200, _tools} = list(access)
    [agent] = agents(ctx.site.id)

    agent
    |> Ash.Changeset.for_update(:revoke, %{why: "lost laptop"},
      actor: ctx.staff,
      tenant: ctx.site.id
    )
    |> Ash.update!()

    assert {401, _refused} = list(access)
    assert refresh(refresh_token, client).status == 400
  end

  test "a refresh token used twice ends the whole sign-in", ctx do
    %{access_token: first, refresh_token: refresh_token, client: client} =
      oauth_sign_in!(ctx.staff, ctx.site.id, "dev")

    assert {200, _tools} = list(first)

    assert %{"access_token" => second} = refresh(refresh_token, client) |> json_response(200)
    assert {200, _tools} = list(second)

    assert refresh(refresh_token, client).status == 400
    assert {401, _refused} = list(second)
    assert [%{revoked_at: %DateTime{}} = ended] = agents(ctx.site.id)
    assert unmarked(ended.revoked_why) =~ "used twice"
    refute SignIns.by_agent?(ended)
  end

  test "an agent of a person who is gone is refused, and no row is made for them again", ctx do
    person = create_user_with_permissions!(@staff, site_id: ctx.site.id)
    %{access_token: access} = oauth_sign_in!(person, ctx.site.id, "dev")
    assert {200, _tools} = list(access)
    assert [_agent] = agents(ctx.site.id)

    Ash.destroy!(person, action: :destroy, authorize?: false, tenant: ctx.site.id)

    assert agents(ctx.site.id) == []
    assert {401, _refused} = list(access)
    assert agents(ctx.site.id) == []
  end

  test "a refresh token of one site is no use on another site's address", ctx do
    %{refresh_token: refresh_token, client: client} =
      oauth_sign_in!(ctx.staff, ctx.site.id, "dev")

    other = create_site!(host: "other#{System.unique_integer([:positive])}.test", active: true)
    cache_site(other)
    :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

    assert refresh(refresh_token, client, other.host).status in [400, 401]
    assert agents(other.id) == []
    assert %{"access_token" => _still} = refresh(refresh_token, client) |> json_response(200)
  end

  test "the answer needs the page's own form: no CSRF token, or a changed request, is refused",
       ctx do
    {params, _verifier} = authorize_params(oauth_client!(ctx.site.id), ctx.site.id)
    page = build_conn_for_host() |> log_in(ctx.staff) |> consent_page(params)
    sealed = sealed(page.resp_body)

    assert_error_sent(403, fn ->
      build_conn_for_host()
      |> log_in(ctx.staff)
      |> put_private(:plug_skip_csrf_protection, false)
      |> post("/oauth/authorize", %{"consent_request" => sealed, "action" => "approve"})
    end)

    tampered =
      build_conn_for_host()
      |> log_in(ctx.staff)
      |> post("/oauth/authorize", %{"consent_request" => sealed <> "x", "action" => "approve"})

    assert html_response(tampered, 400) =~ ~s(data-consent="refused")
    assert get_resp_header(tampered, "location") == []
  end

  test "an address the agent never registered is a page here, never a redirect", ctx do
    client = oauth_client!(ctx.site.id)
    signed_in = log_in(build_conn_for_host(), ctx.staff)

    for address <- [
          "//evil.example/cb",
          "https://evil.example/cb",
          @redirect <> "/../../evil",
          @redirect <> "?next=//evil.example",
          "http://127.0.0.1:33418@evil.example/callback",
          "http://me@127.0.0.1:33418/callback",
          "javascript:alert(1)"
        ] do
      {params, _verifier} = authorize_params(client, ctx.site.id, %{"redirect_uri" => address})
      page = consent_page(signed_in, params)

      assert page.status == 400, address
      assert get_resp_header(page, "location") == [], address
    end
  end

  test "a request that is not valid goes back to the agent only once a person signed in", ctx do
    {params, _verifier} =
      authorize_params(oauth_client!(ctx.site.id), ctx.site.id, %{"code_challenge" => ""})

    [location] = build_conn_for_host() |> consent_page(params) |> get_resp_header("location")
    assert String.starts_with?(location, "/auth")
  end

  test "nobody signed in goes to the site's own sign-in, which comes back only to this page",
       ctx do
    {params, _verifier} =
      authorize_params(oauth_client!(ctx.site.id), ctx.site.id, %{"state" => "//evil.example"})

    [location] = build_conn_for_host() |> consent_page(params) |> get_resp_header("location")
    %URI{host: nil, path: "/auth" <> _rest, query: query} = URI.parse(location)
    %{"return_to" => token} = URI.decode_query(query)

    back = MishkaCmsCoreWeb.ReturnTo.verify(MishkaAutomation.TestEndpoint, token)
    assert "/oauth/authorize?" <> asked = back
    assert URI.decode_query(asked) == params

    assert MishkaCmsCoreWeb.ReturnTo.verify(MishkaAutomation.TestEndpoint, "//evil.example") ==
             nil
  end

  test "the consent page is never kept by a cache, whatever its query, nor drawn in a frame",
       ctx do
    client = oauth_client!(ctx.site.id)
    signed_in = log_in(build_conn_for_host(), ctx.staff)

    for state <- ["one", "two"] do
      {params, _verifier} = authorize_params(client, ctx.site.id, %{"state" => state})
      page = consent_page(signed_in, params)

      assert html_response(page, 200) =~ ~s(data-consent="ask")
      assert get_resp_header(page, "cache-control") == ["no-store"]
      assert [policy] = get_resp_header(page, "content-security-policy")
      assert policy =~ "frame-ancestors 'self'"
    end

    {bad, _verifier} = authorize_params(client, ctx.site.id, %{"client_id" => "nobody"})
    assert get_resp_header(consent_page(signed_in, bad), "cache-control") == ["no-store"]
  end

  test "the consent page lists only the tools the hub's rules leave, as the agent then gets",
       ctx do
    on_exit(fn -> Kept.forget(nil) end)

    before = Application.get_env(:mishka_automation, :hub_full_budget)
    Application.put_env(:mishka_automation, :hub_full_budget, 10_000_000)

    on_exit(fn ->
      if before,
        do: Application.put_env(:mishka_automation, :hub_full_budget, before),
        else: Application.delete_env(:mishka_automation, :hub_full_budget)
    end)

    :ok = test_tools!(ctx)
    admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)
    {:ok, _rule} = Rules.add(admin, ctx.site.id, %{tool: "hub_test:project:update", cap: :never})

    client = oauth_client!(ctx.site.id)
    signed_in = log_in(build_conn_for_host(), ctx.staff)
    {params, verifier} = authorize_params(client, ctx.site.id, %{"scope" => "mcp:dev:write"})
    html = signed_in |> consent_page(params) |> html_response(200)

    names = Enum.sort(listed(html, "tools") ++ listed(html, "changes"))
    assert "hub_test:project:create" in names
    refute "hub_test:project:update" in names

    %{"code" => code} = back_query(answered(ctx.staff, params, "approve", @change))

    %{"access_token" => access} =
      code |> tokens(verifier, client, ctx.site.id) |> json_response(200)

    {200, %{"tools" => tools}} = list(access)
    # The door's own helpers (find_tools, call_tool, ...) aside, the agent gets what it was shown.
    named = for %{"name" => name} <- tools, String.contains?(name, "__"), do: name
    assert named == Enum.map(names, &String.replace(&1, ":", "__"))
  end

  defp back_query_or_empty(conn) do
    case get_resp_header(conn, "location") do
      [location] -> URI.decode_query(URI.parse(location).query || "")
      [] -> %{}
    end
  end
end
