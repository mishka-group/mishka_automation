# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.HubController do
  @moduledoc """
  The MCP hub's address on a site, `/mcp/<group>` (#174), mounted by the host's `:extension_api`
  pipeline (the site from the host, no CSRF, no session sign-in): the request proves itself with
  `Authorization: Bearer <token>`, an access key or an agent's OAuth token
  (`MishkaAutomation.Hub.Auth`).

      claude mcp add --transport http mysite http://localhost:4030/mcp/content \\
        --header "Authorization: Bearer mhub_…"

      claude mcp add --transport http mysite http://localhost:4030/mcp/content
      # no key: the agent opens a browser, its person signs in and approves it (#175)

  | Answer | When |
  |---|---|
  | the protocol's | a live key or token of this site and group (`MishkaAutomation.Hub.Protocol`) |
  | `401` | none or a bad one, with `WWW-Authenticate: Bearer resource_metadata="…", scope="mcp:<group>"` |
  | `403` | an `Origin` that is not one of the site's own addresses |
  | `404` | no such group, or the site has no hub (Automation not installed or switched off) |
  | `405` | `GET` or `DELETE`: the server keeps no stream and no session |
  | `429` | too many failed sign-ins from this address; `retry-after` says how long |

  `/.well-known/oauth-protected-resource/mcp` answers the resource's metadata (RFC 9728) that
  the `401` points to: one resource for the whole hub, `https://<site host>/mcp`, whose
  authorization server is the site itself (`MishkaAutomationWeb.Hub.OAuthController`).
  `/.well-known/oauth-protected-resource/mcp/<group>` answers the same, with only that group's
  scopes.
  """

  use Phoenix.Controller, formats: [:json]

  alias AshAuthentication.Oauth2Server.Metadata
  alias MishkaAutomation.Hub.{Auth, Catalog, Group, OAuth, Protocol}

  @doc "`POST /mcp/:group`: one MCP message, or a batch."
  def post(conn, %{"group" => key}) do
    with %Group{} = group <- Catalog.group(key),
         :ok <- origin(conn) do
      case Auth.caller(conn, key) do
        {:ok, caller} -> Protocol.for(group).handle(conn, caller, group)
        {:error, :closed} -> missing(conn)
        {:error, :unauthorized} -> unauthorized(conn, key)
        {:error, {:slow_down, ms}} -> slow_down(conn, ms)
      end
    else
      nil -> missing(conn)
      :forbidden -> forbidden(conn)
    end
  end

  @doc "`GET` and `DELETE /mcp/:group`: `405`, the server keeps no stream and no session."
  def other(conn, _params) do
    new_conn =
      conn
      |> put_resp_header("allow", "POST")
      |> put_status(405)

    json(new_conn, %{error: "Use POST."})
  end

  @doc """
  `GET /.well-known/oauth-protected-resource/mcp[/:group]`: the resource's metadata, with every
  group's scopes or only the one group's.
  """
  def resource_metadata(conn, params) do
    with {:ok, site_id} <- open_site(conn),
         {:ok, scopes} <- scopes(params) do
      document =
        OAuth
        |> Metadata.protected_resource(%{tenant: site_id})
        |> Map.put("scopes_supported", scopes)

      json(conn, document)
    else
      :missing -> missing(conn)
    end
  end

  defp origin(conn) do
    AshAi.Mcp.Server.check_origin(conn, allowed_origins: &own?(conn.assigns[:current_site], &1))
  end

  defp own?(%{} = site, origin) do
    host = URI.parse(origin).host
    extra = Enum.map(Map.get(site, :allowed_origins) || [], &URI.parse(&1).host)

    is_binary(host) and host in [site.host, Map.get(site, :frontend_domain) | extra]
  end

  defp own?(_no_site, _origin), do: false

  defp unauthorized(conn, key) do
    metadata = base(conn) <> "/.well-known/oauth-protected-resource/mcp"
    scope = OAuth.scope(Catalog.group(key))

    new_conn =
      conn
      |> put_resp_header(
        "www-authenticate",
        ~s(Bearer resource_metadata="#{metadata}", scope="#{scope}")
      )
      |> put_status(401)

    json(new_conn, %{error: "A valid access key or sign-in for this site and group is needed."})
  end

  defp open_site(conn) do
    case conn.assigns[:current_site] do
      %{id: site_id} when is_binary(site_id) ->
        if Auth.open?(site_id), do: {:ok, site_id}, else: :missing

      _no_site ->
        :missing
    end
  end

  defp scopes(%{"group" => key}) do
    case Catalog.group(key) do
      %Group{} = group -> {:ok, [OAuth.scope(group), OAuth.scope(group) <> ":write"]}
      nil -> :missing
    end
  end

  defp scopes(_params), do: {:ok, OAuth.all_scopes()}

  defp slow_down(conn, ms) do
    new_conn =
      conn
      |> put_resp_header("retry-after", Integer.to_string(div(ms + 999, 1000)))
      |> put_status(429)

    json(new_conn, %{error: "Too many failed sign-ins. Wait and try again."})
  end

  defp forbidden(conn) do
    new_conn = put_status(conn, 403)
    json(new_conn, %{error: "This origin may not call the hub."})
  end

  defp missing(conn) do
    new_conn = put_status(conn, 404)
    json(new_conn, %{error: "Not found."})
  end

  defp base(conn) do
    port =
      case {conn.scheme, conn.port} do
        {:https, 443} -> ""
        {:http, 80} -> ""
        {_scheme, port} -> ":#{port}"
      end

    "#{conn.scheme}://#{conn.host}#{port}"
  end
end
