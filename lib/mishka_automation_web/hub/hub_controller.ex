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
  | `401` | none or a bad one, with `WWW-Authenticate: Bearer resource_metadata="…", scope="mcp:<group>"`, and `error="invalid_token"` first when the request sent an `Authorization` (RFC 6750 §3.1) |
  | `403` | an `Origin` that is not one of the site's own addresses: a bare origin whose host is the site's `host`, its `frontend_domain` (with or without a scheme) or one of its `allowed_origins`, as `MishkaCmsCore.Runtime.OriginValidator.site_origins/1` reads them, an international name in its ACE form |
  | `404` | no such group on this site (a paused MCP included), or the site has no hub (Automation not installed or switched off) |
  | `405` | `GET` or `DELETE`: the server keeps no stream and no session |
  | `400` | a message the hub does not take (`MishkaAutomation.Hub.Message`): a JSON-RPC error that names what was wrong; a body that is not JSON is the Parse error `-32700` (`MishkaAutomationWeb.Hub.BodyParser`) |
  | `413` | a body over #{1024} KiB |
  | `429` | too many failed sign-ins from this address, too many calls of an open MCP, or more messages of one key or sign-in than the site takes in a minute (`MishkaAutomation.Hub.Call.message_room/3`); `retry-after` says how long |

  Every answer carries `cache-control: no-store` (RFC 6750 §5.3, as the OAuth server's own
  errors do), so no cache in between keeps a tool's answer or a refusal.

  ## The message

  A signed-in request is read only once its key or sign-in is known, so a stranger learns
  nothing of the hub from its refusals. Its body is then at most #{1024} KiB and one message the
  hub takes (`MishkaAutomation.Hub.Message.check/1`): a key the spec does not name, a wrong type,
  an over-long text or an open object (`capabilities`, `_meta`) too big or too deep is the
  JSON-RPC error `-32600` or `-32602` with one sentence that names it, logged once as a warning,
  and nothing runs. A body that is not JSON is the Parse error `-32700` with `"id": null` and
  `400`, and one over the limit `413`, each logged once too, when the host lists the hub's own
  parser (`MishkaAutomationWeb.Hub.BodyParser`, which reads no more than the limit); without it,
  the host's parser answers a body that is not JSON itself.

  ## An open MCP

  An MCP open to anyone (`access: :open`, #188 stage 7, ADR 0024) is served to nobody
  (`MishkaAutomation.Hub.Open`), whatever `Authorization`, cookie or `mcp-session-id` the request
  carries: none of them is read, so a master's key there gets a stranger's answer. In order, each
  step refusing ends the request:

    1. the site from the host, with the hub on: else `404`;
    2. a request with no `Authorization` is counted by its address first, before anything is
       read (`MishkaAutomation.Hub.OpenLimits.address_room/1`): else `429`;
    3. the MCP by its key (the site's open index, no query) and live: else `404`;
    4. `Origin`: none, or one of the site's own addresses: else `403`;
    5. a request with an `Authorization` is counted by its address now, so every request to an
       open MCP is counted before it can be refused, and the site is not one a master closed
       (`MishkaAutomation.Hub.Open.closed?/1`, ADR 0032): else `404`, never `403`, so a stranger
       learns nothing;
    6. the MCP's other four counters (`MishkaAutomation.Hub.OpenLimits.room/4`): else `429`;
    7. `MishkaAutomation.Hub.Protocol.Open`: the body, the method and the tools; a call it
       refuses counts two against the address (`MishkaAutomation.Hub.OpenLimits.refused/2`).

  No answer is ever `401`, and no answer carries `access-control-allow-origin`; the OAuth metadata
  of an open address is `404`.

  ## Telemetry

    * `[:mishka_cms, :automation_hub, :open, :closed]` (`closed_event/0`) for a request to an open
      MCP of a site a master closed, or whose hub is off, with the metadata `:site_id` and `:group`.

  `/.well-known/oauth-protected-resource/mcp` answers the resource's metadata (RFC 9728) that
  the `401` points to: one resource for the whole hub, `https://<site host>/mcp`, whose
  authorization server is the site itself (`MishkaAutomationWeb.Hub.OAuthController`).
  `/.well-known/oauth-protected-resource/mcp/<group>` answers the same, with only that group's
  scopes. The scopes are the site's own groups: those in code and the MCPs it made (#188).
  """

  use Phoenix.Controller, formats: [:json]

  alias AshAuthentication.Oauth2Server.Metadata
  alias MishkaAutomation.Engine.Origin

  alias MishkaAutomation.Hub.{
    Auth,
    Call,
    Catalog,
    ClientApp,
    Group,
    Message,
    OAuth,
    Open,
    OpenLimits
  }

  alias MishkaAutomation.Hub.OpenLog
  alias MishkaAutomation.Hub.{Protocol, Strict}
  alias MishkaAutomationWeb.Hub.BodyParser
  alias MishkaCmsCore.Runtime.OriginValidator

  @closed [:mishka_cms, :automation_hub, :open, :closed]

  plug(:no_store)

  @doc "The telemetry event of a request to an open MCP that is closed, see the moduledoc."
  @spec closed_event() :: [atom()]
  def closed_event, do: @closed

  @doc """
  `POST /mcp/:group`: one MCP message, or a batch. The group is read once, on the request's site
  (`MishkaAutomation.Hub.Catalog.at/2`: nothing for a group in code, one read for an MCP the site
  made), and handed on to the sign-in and the protocol.
  """
  def post(conn, %{"group" => path}) do
    stranger? = Plug.Conn.get_req_header(conn, "authorization") == []

    with {:ok, site_id} <- site_of(conn),
         :ok <- if(stranger?, do: OpenLimits.address_room(conn), else: :ok),
         %Group{} = group <- Catalog.at(site_id, path),
         :ok <- origin(conn) do
      case group do
        %Group{access: :open} -> open(conn, site_id, group, stranger?)
        %Group{} -> signed_in(conn, group)
      end
    else
      :missing -> missing(conn)
      nil -> missing(conn)
      :forbidden -> forbidden(conn)
      {:slow, _counter, ms} -> too_many(conn, ms)
    end
  end

  defp signed_in(conn, group) do
    case Auth.caller(conn, group) do
      {:ok, caller} -> checked(conn, from_run(caller, run_of(conn, caller)), group)
      {:error, :closed} -> missing(conn)
      {:error, :unauthorized} -> unauthorized(conn, group)
      {:error, {:slow_down, ms}} -> slow_down(conn, ms)
    end
  end

  # A "Call a web address" step that calls its own site's hub with a key signs its run's origin
  # (`MishkaAutomation.Engine.Origin`), so its calls are a run's here too: what the site never
  # allows a workflow, the loop guard and what a run never reads hold for them. Any other header is
  # ignored.
  defp run_of(conn, %{site_id: site_id}),
    do: conn |> get_req_header(Origin.header()) |> List.first() |> Origin.verify(site_id)

  defp from_run(caller, origin),
    do: %{caller | origin: origin, user: Origin.acting(caller.user, origin)}

  # The messages of this request are counted for its key or sign-in first, then the body is JSON of at
  # most `Message.biggest/0` and a message the hub takes, before any
  # protocol reads it (see "The message" in the moduledoc); the app it names is kept on the key, and
  # the call has the app of its own session (`MishkaAutomation.Hub.ClientApp`).
  defp checked(conn, caller, group) do
    with :ok <- Call.message_room(caller, asked(conn.body_params), messages(conn.body_params)),
         :ok <- read(conn),
         true <- Message.fits?(conn, Message.biggest()) || :too_big,
         :ok <- Message.check(conn.body_params, version(conn)),
         :ok <- ClientApp.note(caller, conn.body_params) do
      session = conn |> get_req_header("mcp-session-id") |> List.first()
      named = ClientApp.named(caller, conn.body_params, session)
      Protocol.for(named.tool_group).handle(conn, named, named.tool_group)
    else
      :too_big ->
        Strict.warn("MCP message", "too big", %{site_id: caller.site_id, group: group.key})
        too_big(conn)

      {:refused, id, code, sentence} ->
        Strict.warn("MCP message", sentence, %{site_id: caller.site_id, group: group.key})
        Protocol.refused(conn, id, code, sentence)

      {:refused, {:slow_down, ms}} ->
        too_many(conn, ms)
    end
  end

  defp messages(%{"_json" => [_one | _more] = batch}), do: length(batch)
  defp messages(_one), do: 1

  defp asked(%{"method" => method}) when is_binary(method), do: String.slice(method, 0, 160)
  defp asked(_other), do: "message"

  defp read(conn) do
    case BodyParser.read(conn) do
      :unreadable -> Message.unreadable()
      read -> read
    end
  end

  defp version(conn), do: conn |> get_req_header("mcp-protocol-version") |> List.first()

  @doc "Answers `413`: the body is bigger than the door takes."
  @spec too_big(Plug.Conn.t()) :: Plug.Conn.t()
  def too_big(conn) do
    new_conn = put_status(conn, 413)
    json(new_conn, %{error: "The message is too big."})
  end

  # An open MCP: nobody, whatever the request carries (see "An open MCP" in the moduledoc).
  defp open(conn, site_id, group, counted?) do
    with :ok <- if(counted?, do: :ok, else: OpenLimits.address_room(conn)),
         true <- (Auth.open?(site_id) and not Open.closed?(site_id)) || :closed,
         :ok <- OpenLimits.room(conn, group, site_id, true) do
      Protocol.Open.handle(conn, Open.caller(site_id, group), group)
    else
      :closed ->
        :telemetry.execute(@closed, %{count: 1}, %{site_id: site_id, group: group.key})
        missing(conn)

      {:slow, _counter, ms} ->
        OpenLog.note(%{site_id: site_id, group: group.key, mcp_id: group.mcp_id}, :slowed)
        too_many(conn, ms)
    end
  end

  defp too_many(conn, ms) do
    new_conn =
      conn
      |> put_resp_header("retry-after", Integer.to_string(div(ms + 999, 1000)))
      |> put_status(429)

    json(new_conn, %{error: "Too many messages this minute. Wait and try again."})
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
         {:ok, scopes} <- scopes(site_id, params) do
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
    case OriginValidator.request_origin(origin) do
      {:ok, {_scheme, host, _port}} ->
        site |> OriginValidator.site_origins() |> Enum.any?(&match?({_, ^host, _}, &1))

      :error ->
        false
    end
  end

  defp own?(_no_site, _origin), do: false

  defp no_store(conn, _opts), do: put_resp_header(conn, "cache-control", "no-store")

  # The metadata of this group alone, so a client asks for this group's scopes and no others.
  defp unauthorized(conn, group) do
    metadata = base(conn) <> "/.well-known/oauth-protected-resource/mcp/" <> Group.address(group)
    error = if get_req_header(conn, "authorization") == [], do: nil, else: "invalid_token"

    challenge =
      challenge([
        {"error", error},
        {"resource_metadata", metadata},
        {"scope", OAuth.scope(group)}
      ])

    new_conn =
      conn
      |> put_resp_header("www-authenticate", challenge)
      |> put_status(401)

    json(new_conn, %{error: "A valid access key or sign-in for this MCP on this site is needed."})
  end

  # `WWW-Authenticate: Bearer …` from ordered auth-params, each an RFC 7235 quoted-string with `"`
  # and `\` escaped, nil ones left out: the shape of the OAuth server's own challenge
  # (`AshAuthentication.Phoenix.Oauth2Server.Errors`, whose builder is not public).
  defp challenge(params) do
    params
    |> Enum.reject(&is_nil(elem(&1, 1)))
    |> Enum.map_join(", ", fn {key, value} -> ~s(#{key}="#{quoted(value)}") end)
    |> then(&("Bearer " <> &1))
  end

  defp quoted(value), do: value |> String.replace("\\", "\\\\") |> String.replace(~s("), ~s(\\"))

  defp site_of(conn) do
    case conn.assigns[:current_site] do
      %{id: site_id} when is_binary(site_id) -> {:ok, site_id}
      _no_site -> :missing
    end
  end

  defp open_site(conn) do
    case conn.assigns[:current_site] do
      %{id: site_id} when is_binary(site_id) ->
        if Auth.open?(site_id), do: {:ok, site_id}, else: :missing

      _no_site ->
        :missing
    end
  end

  defp scopes(site_id, %{"group" => path}) do
    case Catalog.at(site_id, path) do
      %Group{access: :open} -> :missing
      %Group{} = group -> {:ok, OAuth.scopes_of(group)}
      nil -> :missing
    end
  end

  defp scopes(site_id, _params), do: {:ok, OAuth.all_scopes(site_id)}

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
