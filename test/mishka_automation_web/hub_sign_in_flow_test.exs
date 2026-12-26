# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubSignInFlowTest do
  @moduledoc """
  The whole browser sign-in, as a client such as Claude Code walks it, one HTTP step after the
  other and each step reading the one before it: a call with no token is refused and names its
  group's metadata, that metadata asks for the group's scopes alone, the client registers, the
  person approves on a consent page served under the CMS's real security headers (whose
  `form-action` must name the client's own address), and the code is spent for a token that calls
  the group.
  """
  # serve_localhost!/1 caches the master site for the whole node, and the headers' mode is the node's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaAutomation.Test.Hub

  alias AshAuthentication.Oauth2Server.PKCE
  alias MishkaAutomation.Hub.Settings
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Settings, as: CoreSettings
  alias MishkaCmsWeb.Runtime.Plugs.SecurityHeaders

  @staff ["admin:dashboard:automation:project", "admin:dashboard:automation:hub:keys"]
  @redirect "http://127.0.0.1:33418/callback"

  setup :serve_localhost!

  setup %{site: site} do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    CoreSettings.put(Settings.keys().registration, true, site_id: site.id)

    before = Application.get_env(:mishka_cms, SecurityHeaders)
    Application.put_env(:mishka_cms, SecurityHeaders, csp: :enforce)

    on_exit(fn ->
      if before,
        do: Application.put_env(:mishka_cms, SecurityHeaders, before),
        else: Application.delete_env(:mishka_cms, SecurityHeaders)
    end)

    %{staff: create_user_with_permissions!(@staff, site_id: site.id)}
  end

  defp path_of(url), do: url |> URI.parse() |> Map.fetch!(:path)

  defp form_action(conn) do
    [policy] = get_resp_header(conn, "content-security-policy")

    policy
    |> String.split(";", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.find_value(fn
      "form-action " <> sources -> String.split(sources, " ", trim: true)
      _other -> nil
    end)
  end

  # A client such as Claude Code asks for every scope the address's own document lists.
  defp all_listed(resource, _challenge), do: Enum.join(resource["scopes_supported"], " ")

  describe "an agent that asks for all its MCP lists signs in from a refused call to its tools" do
    setup ctx do
      :ok =
        plug_in(MishkaCmsCore.Agent.Operation.event(), MishkaAutomation.Test.Hooks.HubOperations)

      :ok = open_to_site_users!(ctx.site.id)
      admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)
      made = [actor: admin, tenant: ctx.site.id, access: :everyone]
      tools = ["hub_test:project:read", "hub_test:project:create"]
      hub_mcp!([key: "shop", tools: tools, reads_only: false] ++ made)
      hub_mcp!([key: "look", tools: tools, reads_only: true] ++ made)

      %{
        people: %{
          master: create_user_with_permissions!(["admin:dashboard:*"]),
          site_admin: admin,
          member: create_user_with_permissions!([], site_id: ctx.site.id)
        }
      }
    end

    for {group, lists} <- [
          {"account", ["mcp:account"]},
          {"dev", ["mcp:dev", "mcp:dev:write"]},
          {"shop", ["mcp:shop", "mcp:shop:write"]},
          {"look", ["mcp:look"]}
        ],
        who <- [:master, :site_admin, :member],
        {group, who} != {"dev", :member} do
      test "#{group}: #{who}", ctx do
        read = "mcp:" <> unquote(group)

        assert %{lists: unquote(lists), scope: ^read} =
                 signs_in!(ctx, unquote(group), &all_listed/2, person: ctx.people[unquote(who)])

        # "Also change things" gives what this person may give, and nothing more.
        gives = if unquote(who) == :member, do: read, else: Enum.join(unquote(lists), " ")

        assert %{scope: ^gives} =
                 signs_in!(ctx, unquote(group), &all_listed/2,
                   person: ctx.people[unquote(who)],
                   may: "change"
                 )
      end
    end
  end

  test "an agent finds the scope of an MCP the site made in the refused call, and only there",
       ctx do
    hub_mcp!(
      key: "shop",
      tools: ["automation:project:list"],
      actor: create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id),
      tenant: ctx.site.id
    )

    %{server: server} =
      signs_in!(ctx, "shop", fn resource, challenge ->
        [_all, scope] = Regex.run(~r/scope="([^"]+)"/, challenge)
        assert scope in resource["scopes_supported"]
        scope
      end)

    refute Enum.any?(server["scopes_supported"], &(&1 =~ "shop"))
    assert "mcp:dev" in server["scopes_supported"]
  end

  # Walks the whole sign-in to `group`, asking for the scope `asks` picks from its address's
  # document and the refused call's challenge, as `person:` (the staff member) who answers `may:`
  # ("read"). Answers the server's own document, the scopes the address lists and the token's scope.
  defp signs_in!(ctx, group, asks, opts \\ []) do
    person = Keyword.get(opts, :person, ctx.staff)
    refused = build_conn_for_host() |> call_hub(nil, group, "tools/list")
    assert refused.status == 401

    assert [challenge] = get_resp_header(refused, "www-authenticate")
    assert [_all, metadata_url] = Regex.run(~r/resource_metadata="([^"]+)"/, challenge)
    assert path_of(metadata_url) == "/.well-known/oauth-protected-resource/mcp/#{group}"

    resource =
      build_conn_for_host() |> get(path_of(metadata_url)) |> json_response(200)

    scope = asks.(resource, challenge)

    server =
      build_conn_for_host()
      |> get("/.well-known/oauth-authorization-server")
      |> json_response(200)

    registered =
      build_conn_for_host()
      |> post(path_of(server["registration_endpoint"]), %{
        "client_name" => "Claude Code",
        "redirect_uris" => [@redirect],
        "grant_types" => ["authorization_code", "refresh_token"],
        "scope" => scope
      })
      |> json_response(201)

    verifier = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

    params = %{
      "response_type" => "code",
      "client_id" => registered["client_id"],
      "redirect_uri" => @redirect,
      "code_challenge" => PKCE.challenge(verifier),
      "code_challenge_method" => "S256",
      "scope" => scope,
      "state" => "st-#{System.unique_integer([:positive])}",
      "resource" => resource["resource"]
    }

    signed_in = fn -> build_conn_for_host() |> log_in(person) end

    page =
      signed_in.()
      |> SecurityHeaders.call([])
      |> get(path_of(server["authorization_endpoint"]) <> "?" <> URI.encode_query(params))

    html = html_response(page, 200)
    assert html =~ ~s(data-consent="ask")
    assert "'self'" in form_action(page)
    assert "http://127.0.0.1:33418" in form_action(page)

    sealed =
      html
      |> LazyHTML.from_document()
      |> LazyHTML.query("input[name=consent_request]")
      |> LazyHTML.attribute("value")
      |> hd()

    approved =
      signed_in.()
      |> post(path_of(server["authorization_endpoint"]), %{
        "consent_request" => sealed,
        "action" => "approve",
        "may" => Keyword.get(opts, :may, "read")
      })

    assert [location] = get_resp_header(approved, "location")
    assert String.starts_with?(location, @redirect)

    assert %{"code" => code, "state" => state} =
             location |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

    assert state == params["state"]

    assert %{"access_token" => access, "token_type" => "Bearer", "scope" => given} =
             build_conn_for_host()
             |> post(path_of(server["token_endpoint"]), %{
               "grant_type" => "authorization_code",
               "code" => code,
               "client_id" => registered["client_id"],
               "redirect_uri" => @redirect,
               "code_verifier" => verifier,
               "resource" => resource["resource"]
             })
             |> json_response(200)

    assert {200, %{"tools" => [_ | _]}} =
             build_conn_for_host() |> call_hub(access, group, "tools/list") |> hub_answer()

    %{server: server, lists: resource["scopes_supported"], scope: given}
  end
end
