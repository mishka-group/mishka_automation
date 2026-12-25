# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.OAuthController do
  @moduledoc """
  The agent-facing addresses of the MCP hub's OAuth server (#175, `MishkaAutomation.Hub.OAuth`),
  on a site's own address, in the host's `:extension_api` pipeline (the site from the host, no
  session, no CSRF):

  | Address | Answer |
  |---|---|
  | `GET /.well-known/oauth-authorization-server` | the server's metadata (RFC 8414), its scopes the site's own groups, `registration_endpoint` only on a site that opened registration |
  | `POST /oauth/token` | a code or a refresh token for tokens (PKCE checked, refresh tokens rotated) |
  | `POST /oauth/revoke` | ends a refresh token's whole family (RFC 7009) |
  | `POST /oauth/register` | an agent registers itself (RFC 7591); `404` unless the site opened it |

  Each sets the site as the Ash tenant and hands the request to the library's
  `AshAuthentication.Phoenix.Oauth2Server.ProtocolRouter`, so every row read or written is the
  site's. A site without the hub answers `404` on every one.

  Before the library reads a `POST`, its body is at most #{16} KiB and each parameter the server
  reads is text of a bounded length (`MishkaAutomation.Hub.OAuth.Request`); otherwise `400` with
  `invalid_request` (`invalid_client_metadata` for a registration) and one sentence that names
  it, logged once. A parameter the server does not read passes, as RFC 6749 and RFC 7591 ask.

  Registration is limited per address too: #{5} an hour (`MishkaCmsCore.Runtime.States.RateLimitState`,
  under `"hub:register:<site id>:<address>"`), then `429`; so are a token request and a
  revocation, together a number a minute a developer sets
  (`MishkaAutomation.Hub.OAuth.Request.left/3`), then `429` with `retry-after`.
  """

  use Phoenix.Controller, formats: [:json]
  use Gettext, backend: MishkaCmsCore.Gettext

  alias AshAuthentication.Oauth2Server.Metadata
  alias AshAuthentication.Phoenix.Oauth2Server.ProtocolRouter
  alias MishkaAutomation.Hub.{Auth, Message, OAuth, Settings, Strict}
  alias MishkaAutomation.Hub.OAuth.Request
  alias MishkaCmsCore.Runtime.States.RateLimitState

  @registrations 5
  @window :timer.hours(1)

  @doc "`GET /.well-known/oauth-authorization-server`: the server's metadata on this site."
  def metadata(conn, _params) do
    with {:ok, site_id} <- site(conn) do
      document =
        OAuth
        |> Metadata.authorization_server(%{tenant: site_id})
        |> Map.put("scopes_supported", OAuth.all_scopes(site_id))
        |> drop_registration(Settings.registration?(site_id))

      new_conn = put_resp_header(conn, "cache-control", "no-store")
      json(new_conn, document)
    end
  end

  @doc "`POST /oauth/token`: tokens for a code or a refresh token."
  def token(conn, _params) do
    with {:ok, site_id} <- site(conn),
         :ok <- tokens_left(conn, site_id),
         :ok <- checked(conn, :token),
         do: forwarded(conn, "token")
  end

  @doc "`POST /oauth/revoke`: ends a refresh token's family."
  def revoke(conn, _params) do
    with {:ok, site_id} <- site(conn),
         :ok <- tokens_left(conn, site_id),
         :ok <- checked(conn, :revoke),
         do: forwarded(conn, "revoke")
  end

  @doc "`POST /oauth/register`: an agent registers itself, on a site that opened registration."
  def register(conn, _params) do
    with {:ok, site_id} <- site(conn),
         true <- Settings.registration?(site_id) || missing(conn),
         :ok <- registration_left(conn, site_id),
         :ok <- checked(conn, :register) do
      forwarded(conn, "register")
    end
  end

  # The body is at most `Request.biggest/0` and each parameter the server reads of the right type
  # and length (`MishkaAutomation.Hub.OAuth.Request`), in the OAuth error vocabulary.
  defp checked(conn, kind) do
    with true <- Message.fits?(conn, Request.biggest()) || too_big(),
         :ok <- Request.check(kind, conn.body_params) do
      :ok
    else
      {:error, sentence} ->
        Strict.warn("OAuth #{kind}", sentence, site_facts(conn))
        new_conn = put_status(conn, 400)
        json(new_conn, %{error: error_code(kind), error_description: sentence})
    end
  end

  defp too_big, do: {:error, gettext("The request is too big.")}

  defp error_code(:register), do: "invalid_client_metadata"
  defp error_code(_token_or_revoke), do: "invalid_request"

  defp site_facts(conn) do
    case conn.assigns[:current_site] do
      %{id: site_id} -> %{site_id: site_id}
      _no_site -> %{}
    end
  end

  defp forwarded(conn, path) do
    with {:ok, site_id} <- site(conn) do
      conn
      |> Ash.PlugHelpers.set_tenant(site_id)
      |> Map.put(:path_info, [path])
      |> ProtocolRouter.call(ProtocolRouter.init(oauth2_server: OAuth))
    end
  end

  defp site(conn) do
    case conn.assigns[:current_site] do
      %{id: site_id} when is_binary(site_id) ->
        if Auth.open?(site_id), do: {:ok, site_id}, else: missing(conn)

      _no_site ->
        missing(conn)
    end
  end

  defp registration_left(conn, site_id) do
    key = "hub:register:#{site_id}:#{Auth.address(conn)}"

    case RateLimitState.hit(key, @window, @registrations) do
      {:allow, _count} ->
        :ok

      _denied ->
        new_conn = put_status(conn, 429)
        json(new_conn, %{error: "slow_down", error_description: "too many registrations"})
    end
  end

  defp tokens_left(conn, site_id) do
    case Request.left(:token, site_id, Auth.address(conn)) do
      :ok ->
        :ok

      {:slow_down, wait} ->
        conn
        |> put_resp_header("retry-after", Integer.to_string(div(wait + 999, 1000)))
        |> put_status(429)
        |> json(%{error: "slow_down", error_description: "too many token requests"})
    end
  end

  defp drop_registration(document, true), do: document
  defp drop_registration(document, false), do: Map.delete(document, "registration_endpoint")

  defp missing(conn) do
    new_conn = put_status(conn, 404)
    json(new_conn, %{error: "not_found"})
  end
end
