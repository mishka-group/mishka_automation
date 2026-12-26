# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.McpAccessTest do
  @moduledoc """
  Who may use an MCP a site made (#188, stage 3): its staff, only the people on its list, or
  everyone of the site. Whoever it is, a person who is not staff stays under the site user rules
  (the site's switch, read only, only tools open to site users), a master always may, a person of
  another site never; the key form, the consent page and the door ask the same question, and a
  change of the list or of the access counts on the very next call.
  """
  # serve_localhost!/1 caches the master site for the whole node, and the tools are global plugins.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaAutomation.Test.Hub

  alias AshAuthentication.Oauth2Server.PKCE
  alias MishkaAutomation.Hub.{Auth, Catalog, OAuth}
  alias MishkaAutomation.{HubClient, HubMcpPerson, Project}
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
    staff = create_user_with_permissions!([@area], site_id: site.id)
    member = create_user_with_permissions!([], site_id: site.id)
    %{admin: admin, staff: staff, member: member}
  end

  defp mcp!(ctx, access, opts \\ []) do
    hub_mcp!(
      key: Keyword.get(opts, :key, "shop"),
      tools: @picked,
      access: access,
      reads_only: Keyword.get(opts, :reads_only, false),
      actor: ctx.admin,
      tenant: ctx.site.id
    )
  end

  defp key(ctx, person, group, opts \\ []) do
    HubClient
    |> Ash.Changeset.for_create(
      :issue,
      %{
        name: "key-#{System.unique_integer([:positive])}",
        group: group,
        user_id: person.id,
        read_only: Keyword.get(opts, :read_only, true)
      },
      actor: ctx.admin,
      tenant: ctx.site.id
    )
    |> Ash.create()
  end

  defp key!(ctx, person, group, opts \\ []) do
    {:ok, key} = key(ctx, person, group, opts)
    key.__metadata__.token
  end

  defp list!(ctx, person, mcp), do: hub_mcp_person!(mcp, person, actor: ctx.admin)

  defp list(token, path \\ "shop", host \\ "localhost"),
    do: host |> build_conn_for_host() |> call_hub(token, path, "tools/list") |> hub_answer()

  defp names({200, %{"tools" => tools}}),
    do: tools |> Enum.map(& &1["name"]) |> Enum.filter(&String.starts_with?(&1, "hub_test"))

  defp authorize_params(client, scope, site_id, verifier),
    do: %{
      "response_type" => "code",
      "client_id" => client.id,
      "redirect_uri" => @redirect,
      "code_challenge" => PKCE.challenge(verifier),
      "code_challenge_method" => "S256",
      "scope" => scope,
      "state" => "st",
      "resource" => OAuth.resource_url(%{tenant: site_id})
    }

  defp verifier, do: 32 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  defp consent(user, scope, site_id),
    do: site_id |> oauth_client!() |> authorize_params(scope, site_id, verifier()) |> ask(user)

  defp ask(params, user),
    do:
      build_conn_for_host()
      |> log_in(user)
      |> get("/oauth/authorize?" <> URI.encode_query(params))

  # Asks for `scope` and posts "approve" with `answer` beside it, whatever the page offered, then
  # spends the code: the token response.
  defp approve!(user, scope, site_id, answer) do
    {client, verifier} = {oauth_client!(site_id), verifier()}
    page = client |> authorize_params(scope, site_id, verifier) |> ask(user)
    assert asked?(page)

    [sealed] =
      page.resp_body
      |> LazyHTML.from_document()
      |> LazyHTML.query("input[name=consent_request]")
      |> LazyHTML.attribute("value")

    answered =
      build_conn_for_host()
      |> log_in(user)
      |> post(
        "/oauth/authorize",
        Map.merge(answer, %{"consent_request" => sealed, "action" => "approve"})
      )

    build_conn_for_host()
    |> post("/oauth/token", %{
      "grant_type" => "authorization_code",
      "code" => back_query(answered)["code"],
      "client_id" => client.id,
      "redirect_uri" => @redirect,
      "code_verifier" => verifier,
      "resource" => OAuth.resource_url(%{tenant: site_id})
    })
    |> json_response(200)
  end

  defp asked?(conn), do: conn.status == 200 and conn.resp_body =~ ~s(data-consent="ask")

  defp offers_change?(conn), do: conn.resp_body =~ ~s(data-consent="may")

  defp error_of(conn), do: back_query(conn)["error"]

  defp back_query(conn) do
    [location] = get_resp_header(conn, "location")
    location |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
  end

  describe "staff" do
    test "a person with nothing under admin:dashboard gets no key and no sign-in on it", ctx do
      mcp!(ctx, :staff)
      :ok = open_to_site_users!(ctx.site.id)

      assert {:error, %Ash.Error.Invalid{}} = key(ctx, ctx.member, "shop")
      refute asked?(consent(ctx.member, "mcp:shop", ctx.site.id))
      assert {200, _tools} = list(key!(ctx, ctx.staff, "shop"))
      assert asked?(consent(ctx.staff, "mcp:shop", ctx.site.id))
    end
  end

  describe "people" do
    test "a listed staff person's key works; an unlisted one is refused at the key form, the consent page and the door",
         ctx do
      shop = mcp!(ctx, :people)
      list!(ctx, ctx.staff, shop)
      other_staff = create_user_with_permissions!([@area], site_id: ctx.site.id)

      assert {200, _tools} = list(key!(ctx, ctx.staff, "shop"))
      assert asked?(consent(ctx.staff, "mcp:shop", ctx.site.id))

      assert {:error, %Ash.Error.Invalid{}} = key(ctx, other_staff, "shop")
      assert error_of(consent(other_staff, "mcp:shop", ctx.site.id)) == "access_denied"

      %{access_token: token} = oauth_sign_in!(other_staff, ctx.site.id, "shop")
      assert {401, _refused} = list(token)
    end

    test "a master always may", ctx do
      mcp!(ctx, :people)
      master = create_user_with_permissions!(["*"])

      key =
        hub_key!(
          group: "shop",
          site_id: ctx.site.id,
          read_only: false,
          actor: master,
          tenant: ctx.site.id
        )

      assert {200, _tools} = list(key.__metadata__.token)
      assert asked?(consent(master, "mcp:shop", ctx.site.id))
    end

    test "taken off the list, the very next call is 401 and nothing else of theirs stops", ctx do
      shop = mcp!(ctx, :people)
      listed = list!(ctx, ctx.staff, shop)
      token = key!(ctx, ctx.staff, "shop")
      dev = key!(ctx, ctx.staff, "dev")
      assert {200, _tools} = list(token)

      listed
      |> Ash.Changeset.for_destroy(:remove, %{}, actor: ctx.admin, tenant: ctx.site.id)
      |> Ash.destroy!()

      assert {401, _refused} = list(token)
      assert {200, _tools} = list(dev, "dev")
    end

    test "a listed site user works only while the site lets its users in, reads only, and only tools open to them",
         ctx do
      shop = mcp!(ctx, :people)
      list!(ctx, ctx.member, shop)
      :ok = open_to_site_users!(ctx.site.id, [])
      token = key!(ctx, ctx.member, "shop")

      assert names(list(token)) == ["hub_test-my_projects"]
      assert {:error, %Ash.Error.Invalid{}} = key(ctx, ctx.member, "shop", read_only: false)
      assert asked?(consent(ctx.member, "mcp:shop", ctx.site.id))

      :ok = close_to_site_users!(ctx.site.id)
      assert {401, _refused} = list(token)
    end

    test "a listed site user is asked for reading alone, and an answer that asks to change gives no write",
         ctx do
      shop = mcp!(ctx, :people)
      list!(ctx, ctx.member, shop)
      :ok = open_to_site_users!(ctx.site.id, [])
      both = "mcp:shop mcp:shop:write"

      # On the same MCP staff of the site is offered the choice, and the same answer gives it.
      list!(ctx, ctx.staff, shop)
      assert offers_change?(consent(ctx.staff, both, ctx.site.id))
      assert %{"scope" => ^both} = approve!(ctx.staff, both, ctx.site.id, %{"may" => "change"})

      for scope <- ["mcp:shop:write", both] do
        page = consent(ctx.member, scope, ctx.site.id)
        assert asked?(page)
        refute offers_change?(page)

        answer = %{"may" => "change", "scope" => scope}
        assert %{"scope" => "mcp:shop"} = given = approve!(ctx.member, scope, ctx.site.id, answer)
        token = given["access_token"]
        assert names(list(token)) == ["hub_test-my_projects"]

        create = %{
          "name" => "hub_test-project-create",
          "arguments" => %{"input" => %{"name" => "Launch"}}
        }

        conn = build_conn_for_host() |> call_hub(token, "shop", "tools/call", create)
        assert {200, %{"isError" => true}} = hub_answer(conn)
      end

      assert HubClient
             |> Ash.read!(authorize?: false, tenant: ctx.site.id)
             |> Enum.filter(&(&1.user_id == ctx.member.id and not &1.read_only)) == []

      assert Ash.read!(Project, authorize?: false, tenant: ctx.site.id) == []
    end

    test "a manager makes a key that acts as a listed person, never with more than they hold",
         ctx do
      shop = mcp!(ctx, :people)
      list!(ctx, ctx.staff, shop)
      assert {200, _tools} = list(key!(ctx, ctx.staff, "shop"))

      boss = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)
      list!(ctx, boss, shop)
      assert {:error, %Ash.Error.Invalid{}} = key(ctx, boss, "shop")
    end

    test "a person of another site cannot be listed", ctx do
      shop = mcp!(ctx, :people)
      other = create_site!(host: "other#{System.unique_integer([:positive])}.test", active: true)
      stranger = create_user_with_permissions!([@area], site_id: other.id)

      assert {:error, _refused} =
               HubMcpPerson
               |> Ash.Changeset.for_create(:add, %{mcp_id: shop.id, user_id: stranger.id},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.create()
    end

    test "a person is listed once, stays with a deleted MCP, and goes when it is deleted for good",
         ctx do
      shop = mcp!(ctx, :people)
      list!(ctx, ctx.staff, shop)

      assert {:error, _twice} =
               HubMcpPerson
               |> Ash.Changeset.for_create(:add, %{mcp_id: shop.id, user_id: ctx.staff.id},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.create()

      :ok =
        shop
        |> Ash.Changeset.for_destroy(:remove, %{why: "x"}, actor: ctx.admin, tenant: ctx.site.id)
        |> Ash.destroy()

      assert [_kept] = Ash.read!(HubMcpPerson, authorize?: false, tenant: ctx.site.id)

      :ok =
        MishkaAutomation.HubMcp
        |> Ash.get!(shop.id, action: :master_get_archived, authorize?: false)
        |> Ash.Changeset.for_destroy(:master_permanent_destroy, %{}, authorize?: false)
        |> Ash.destroy()

      assert Ash.read!(HubMcpPerson, authorize?: false, tenant: ctx.site.id) == []
    end
  end

  describe "everyone" do
    test "any signed-in person of the site, under the site user rules; a person of another site never",
         ctx do
      mcp!(ctx, :everyone)
      :ok = open_to_site_users!(ctx.site.id, [])

      assert names(list(key!(ctx, ctx.member, "shop"))) == ["hub_test-my_projects"]

      assert Enum.sort(names(list(key!(ctx, ctx.staff, "shop", read_only: false)))) ==
               ["hub_test-my_projects", "hub_test__project__create", "hub_test__project__read"]

      other = create_site!(host: "other#{System.unique_integer([:positive])}.test", active: true)
      cache_site(other)
      :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")
      stranger = create_user_with_permissions!([], site_id: other.id)
      refute asked?(consent(stranger, "mcp:shop", ctx.site.id))
    end

    test "a site that keeps its users out lets only its staff in", ctx do
      mcp!(ctx, :everyone)
      :ok = open_to_site_users!(ctx.site.id, [])
      token = key!(ctx, ctx.member, "shop")
      :ok = close_to_site_users!(ctx.site.id)

      assert {401, _refused} = list(token)
      assert {200, _tools} = list(key!(ctx, ctx.staff, "shop"))
    end

    test "changing it to people stops an unlisted person's key on its next call", ctx do
      shop = mcp!(ctx, :everyone)
      token = key!(ctx, ctx.staff, "shop")
      assert {200, _tools} = list(token)

      shop
      |> Ash.Changeset.for_update(:edit, %{access: :people},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.update!()

      assert {401, _refused} = list(token)
    end
  end

  test "an agent on each of two MCPs sees exactly the tools that one holds", ctx do
    mcp =
      &hub_mcp!([reads_only: false, actor: ctx.admin, tenant: ctx.site.id] ++ &1)

    listed = mcp.(key: "listed", tools: ["hub_test:project:create"], access: :people)
    mcp.(key: "open-to-all", tools: ["hub_test.my_projects"], access: :everyone)
    list!(ctx, ctx.staff, listed)
    seen = &(ctx |> key!(ctx.staff, &1, read_only: false) |> list(&1) |> names())

    assert seen.("listed") == ["hub_test__project__create"]
    assert seen.("open-to-all") == ["hub_test-my_projects"]
  end

  describe "what it reads" do
    test "a people MCP reads one row more a request, its person on the list; the others none",
         ctx do
      people = mcp!(ctx, :people, key: "listed")
      list!(ctx, ctx.staff, people)
      mcp!(ctx, :everyone, key: "everyone")
      listed = key!(ctx, ctx.staff, "listed")
      everyone = key!(ctx, ctx.staff, "everyone")
      list(listed, "listed")
      list(everyone, "everyone")

      {_answer, by_list} = MishkaAutomation.Test.Case.queries(fn -> list(listed, "listed") end)
      {_answer, open} = MishkaAutomation.Test.Case.queries(fn -> list(everyone, "everyone") end)

      assert Enum.count(by_list, &(&1 == "mishka_automation_hub_mcp_people")) == 1
      refute "mishka_automation_hub_mcp_people" in open
      assert Enum.sort(by_list -- ["mishka_automation_hub_mcp_people"]) == Enum.sort(open)
    end
  end

  test "may_use?/2 answers the same as the door for a caller built by hand", ctx do
    shop = mcp!(ctx, :people)
    group = Catalog.group(ctx.site.id, "shop")

    {:ok, caller} =
      MishkaAutomation.Hub.Caller.builder(%{user: ctx.staff, site_id: ctx.site.id, group: "shop"})

    refute Auth.may_use?(caller, group)
    list!(ctx, ctx.staff, shop)
    assert Auth.may_use?(caller, group)
  end
end
