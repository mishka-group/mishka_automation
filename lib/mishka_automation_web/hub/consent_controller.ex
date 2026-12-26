# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ConsentController do
  @moduledoc """
  The consent page of the MCP hub's OAuth sign-in (#175), `GET` and `POST /oauth/authorize` on a
  site's own address, in the host's browser pipeline (the site from the host, the signed-in person
  from the session, CSRF on the form).

  `GET` first bounds each parameter the library reads (`MishkaAutomation.Hub.OAuth.Request`: text
  of a bounded length; others pass, as RFC 6749 asks), a
  page here with one sentence otherwise, then checks the agent's request
  (`AshAuthentication.Oauth2Server.Authorize.validate_request/3`:
  a known client and one of its own addresses to go back to, PKCE with `S256`, the site's own
  resource; the library's scope check is off, ADR 0022) and then the scope and the person:

    * nobody signed in: off to the site's sign-in page, which comes back here
      (`MishkaCmsCoreWeb.ReturnTo`);
    * the person must be of this site, or a master;
    * the scope must name exactly one group of this site (`mcp:<group>`, a group in code or an MCP
      the site made, `MishkaAutomation.Hub.OAuth.groups_of/2`), and nothing else: any other word
      is `invalid_scope`. Asking for `mcp:<group>:write` is never refused: an agent asks for every
      scope the document lists before anyone signs in, and the answer gives what its person may
      give;
    * the person must be allowed the group on this site, as on every call
      (`MishkaAutomation.Hub.Auth.may_use?/2`).

  Then it shows the agent's name, where it goes back to, the site, the group, what the agent
  may do and the tools it gets once every rule is read (#193: only what the hub's verdict leaves,
  `MishkaAutomation.Hub.Catalog.for/2`), every time: an earlier approval never skips the question.

  ## Only read, or change things too

  What the agent asked for is not what it gets: some ask for `mcp:<group>` alone, others, as Claude
  Code does, for both words. A person who may let an agent change something there (a master or staff
  of this site, `MishkaAutomation.Hub.Caller.staff_of?/2`, never a site user, and a tool of the
  group that they may run changes something) picks "Only read", picked already, or "Also change
  things"; for everyone else it only reads, and the page has no choice. The answer's `may` counts
  as `"change"` only while its person still has that choice, by the same function the page asks;
  anything else only reads. The scope it stands for (`MishkaAutomation.Hub.OAuth.granted/2`)
  takes the place of the agent's in the sealed request before the library checks that request
  and before the person is asked for again, so an answer never gives more than its person may.

  A person whose agent would get no tool at all reads why (their own rights, a rule of the site, or
  an MCP with no tool), and has no Allow button.

  Approving keeps it
  (`MishkaAutomation.HubOAuthConsent`), renews the session and sends the agent back with a
  ten-minute code; denying sends it back with `access_denied`. The form carries the checked request
  sealed for ten minutes (`Plug.Crypto.sign/3`), so `POST` checks the same request again and
  nothing the browser changes reaches the code.

  Both are counted per address and site (`MishkaAutomation.Hub.OAuth.Request.left/3`): past the
  number a minute a developer sets, a page that says so, `429` with `retry-after`.

  An error before the agent's own address is known (no client, an address it never registered)
  is a page here, never a redirect (OAuth 2.1 §4.1.2.1); any later one goes back to the agent, once
  a person signed in (RFC 9700 §4.11.2). An address the agent goes back to is a strict URI with no
  user info. A site without the hub answers `404`.

  The page is drawn in the host's root layout with the admin's stylesheet, so the site's own
  Content-Security-Policy stands as it is. Every answer is `cache-control: no-store`, whatever its
  query, and the host's browser pipeline keeps it out of other sites' frames (`frame-ancestors 'self'`).
  """

  use Phoenix.Controller, formats: [:html]
  use Gettext, backend: MishkaCmsCore.Gettext

  import Plug.Conn

  alias AshAuthentication.Oauth2Server.Authorize
  alias AshAuthentication.Phoenix.Oauth2Server.Consent
  alias MishkaAutomation.Hub.{Auth, Caller, Catalog, Group, OAuth, Strict}
  alias MishkaAutomation.Hub.OAuth.Request
  alias MishkaAutomation.Tools.Handed
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Languages
  alias MishkaCmsCore.Runtime.Plugs.SiteLookupPlug
  alias MishkaCmsCoreWeb.ReturnTo

  plug(:no_store)

  @salt "mishka_automation hub consent v1"
  @max_age 600
  @sealed ~w(client_id redirect_uri code_challenge scope state resource)
  @policies ~w(content-security-policy content-security-policy-report-only)

  @doc "`GET /oauth/authorize`: the agent's request, checked, then the question."
  def show(conn, params) do
    with {:ok, site_id} <- site(conn),
         :ok <- asks_left(conn, site_id),
         :ok <- bounded(conn, params),
         {:ok, validated} <- validated(conn, params, site_id),
         {:ok, user} <- signed_in(conn) do
      case asked(user, site_id, validated.scope) do
        {:ok, group, _asked} ->
          ask(conn, validated, user, group)

        {:error, code, why} ->
          Consent.complete(
            conn,
            request(user, site_id, validated, "GET", nil),
            {:error, code, why}
          )
      end
    else
      {:halt, new_conn} -> new_conn
    end
  end

  @doc "`POST /oauth/authorize`: the person's answer, `approve` or `deny`, to a sealed request."
  def answer(conn, %{"consent_request" => sealed, "action" => action})
      when action in ["approve", "deny"] do
    with {:ok, site_id} <- site(conn),
         :ok <- asks_left(conn, site_id),
         {:ok, params} <- unsealed(conn, sealed),
         {:ok, user} <- signed_in(conn),
         chosen = chosen(params, conn.params["may"], user, site_id),
         {:ok, validated} <- validated(conn, chosen, site_id) do
      request = request(user, site_id, validated, "POST", action)

      case {action, allowed(user, site_id, validated)} do
        {"approve", {:ok, _group, _given}} ->
          Authorize.grant_consent!(OAuth, user, validated.client, validated.scope,
            tenant: site_id
          )

          Consent.complete(conn, request, :approved)

        {"approve", {:error, code, why}} ->
          Consent.complete(conn, request, {:error, code, why})

        {"deny", _allowed} ->
          Consent.complete(conn, request, :denied)
      end
    else
      {:halt, new_conn} -> new_conn
    end
  end

  def answer(conn, _params) do
    {:halt, new_conn} = refused(conn, 400, gettext("This answer is not complete."))
    new_conn
  end

  defp site(conn) do
    case conn.assigns[:current_site] do
      %{id: site_id} when is_binary(site_id) ->
        if Auth.open?(site_id),
          do: {:ok, site_id},
          else: refused(conn, 404, gettext("Not found."))

      _no_site ->
        refused(conn, 404, gettext("Not found."))
    end
  end

  # The request with the scope its person picked in place of the one the agent asked for. A scope
  # that is not one group of the site stays as it is, and `allowed/3` refuses it.
  defp chosen(params, may, user, site_id) do
    case OAuth.groups_of(params["scope"], site_id) do
      {:ok, [{group, _asked}]} ->
        Map.put(params, "scope", OAuth.granted(group, given(may, caller(user, site_id, group))))

      _not_one ->
        params
    end
  end

  # "Also change things" counts only while this person has the choice: the page's own question
  # (`tools_of/1`), asked again.
  defp given("change", caller) do
    case tools_of(caller) do
      {_reads, []} -> :read
      {_reads, _changes} -> :write
    end
  end

  defp given(_read, _caller), do: :read

  # The consent page's calls a minute from one address (`MishkaAutomation.Hub.OAuth.Request.left/3`).
  defp asks_left(conn, site_id) do
    case Request.left(:authorize, site_id, Auth.address(conn)) do
      :ok ->
        :ok

      {:slow_down, wait} ->
        conn
        |> put_resp_header("retry-after", Integer.to_string(div(wait + 999, 1000)))
        |> refused(429, gettext("Too many requests from your address. Try again in a minute."))
    end
  end

  # Each parameter the library reads is text of a bounded length (`MishkaAutomation.Hub.OAuth.Request`).
  defp bounded(conn, params) do
    case Request.check(:authorize, params) do
      :ok ->
        :ok

      {:error, sentence} ->
        Strict.warn("OAuth authorize", sentence, %{site_id: conn.assigns[:current_site].id})
        refused(conn, 400, sentence)
    end
  end

  defp validated(conn, params, site_id) do
    case plain_address?(params["redirect_uri"]) &&
           Authorize.validate_request(OAuth, params, tenant: site_id) do
      {:ok, validated} ->
        {:ok, validated}

      {:error, :bad_client, _code, _why} ->
        refused(conn, 400, gettext("This agent is not known to this site."))

      wrong when wrong in [false, {:error, :bad_redirect_uri}] ->
        refused(
          conn,
          400,
          gettext("This agent asked to go back to an address it never registered.")
        )

      {:error, code, why} ->
        with {:ok, _user} <- signed_in(conn), do: back(conn, site_id, params, code, why)
    end
  end

  # The answer is sent to the address as it came, so everyone must read it alike: a strict URI with
  # no user part.
  defp plain_address?(address) when is_binary(address) and address != "",
    do: match?({:ok, %URI{userinfo: nil}}, URI.new(address))

  defp plain_address?(_omitted), do: true

  defp back(conn, site_id, params, code, why) do
    case Authorize.error_redirect_uri(OAuth, params, tenant: site_id) do
      {:ok, redirect_uri} ->
        query =
          %{
            "error" => code,
            "error_description" => why,
            "iss" => OAuth.issuer_url(%{tenant: site_id})
          }
          |> maybe_put("state", params["state"])

        new_conn =
          redirect(conn,
            external: redirect_uri <> joiner(redirect_uri) <> URI.encode_query(query)
          )

        {:halt, halt(new_conn)}

      :error ->
        refused(conn, 400, why)
    end
  end

  defp signed_in(conn) do
    case conn.assigns[:current_user] do
      %{id: _id} = user ->
        {:ok, Ash.load!(user, [permissions: [:name]], authorize?: false)}

      _nobody ->
        site_id = conn.assigns.current_site.id
        sign_in = SiteLookupPlug.auth_address(get_session(conn, Languages.session()), site_id)
        here = conn.request_path <> "?" <> conn.query_string
        new_conn = redirect(conn, to: ReturnTo.returning(sign_in, here))
        {:halt, halt(new_conn)}
    end
  end

  # The answer's scope is what its person gives (`chosen/4`), so the write word there needs staff.
  defp allowed(user, site_id, validated) do
    with {:ok, _group, given} = allowed <- asked(user, site_id, validated.scope),
         :ok <- write_for_staff(user, site_id, given) do
      allowed
    end
  end

  # The one group the scope names, when this person may use it here, whichever words name it.
  defp asked(user, site_id, scope) do
    with true <- is_nil(user.site_id) or user.site_id == site_id,
         [{group, given}] <- one_group(scope, site_id),
         {:ok, caller} <-
           Caller.builder(%{user: user, site_id: site_id, group: group.key}),
         true <- Auth.may_use?(caller, group) do
      {:ok, group, given}
    else
      :many ->
        {:error, "invalid_scope", "name exactly one MCP of this site, as mcp:<its address>"}

      _not_allowed ->
        {:error, "access_denied", "this person may not use this MCP on this site"}
    end
  end

  defp one_group(scope, site_id) do
    case OAuth.groups_of(scope, site_id) do
      {:ok, [one]} -> [one]
      _unknown_none_or_many -> :many
    end
  end

  defp write_for_staff(_user, _site_id, :read), do: :ok

  defp write_for_staff(user, site_id, :write) do
    case Caller.staff_of?(user, site_id) do
      true -> :ok
      false -> {:error, "invalid_scope", "only staff of this site may let an agent change things"}
    end
  end

  defp ask(conn, validated, user, %Group{} = group) do
    caller = caller(user, site_id_of(conn), group)
    {reads, changes} = tools_of(caller)

    sealed =
      Plug.Crypto.sign(OAuth.signing_secret(), @salt, Map.take(params_of(validated), @sealed))

    conn
    |> allow_form_to(validated.redirect_uri)
    |> put_view(html: MishkaAutomationWeb.Hub.ConsentHTML)
    |> put_layout(false)
    |> assign(:admin_css, true)
    |> assign(:page_title, gettext("Allow an agent"))
    |> render(:show,
      agent: validated.client.client_name |> Handed.clean() |> String.slice(0, 80),
      back_to: URI.parse(validated.redirect_uri).host || validated.redirect_uri,
      site: conn.assigns.current_site,
      group: group,
      reads: reads,
      changes: changes,
      none: if(reads == [] and changes == [], do: none_why(caller)),
      user: user,
      sealed: sealed,
      action: conn.request_path
    )
  end

  defp site_id_of(conn), do: conn.assigns.current_site.id

  # The answer to this page goes back to the agent's own address, and a browser holds a form's
  # redirect to the page's `form-action` too, so this one page also lets its form send there.
  defp allow_form_to(conn, redirect_uri) do
    case origin_of(redirect_uri) do
      nil -> conn
      origin -> Enum.reduce(@policies, conn, &widen_form_action(&2, &1, origin))
    end
  end

  defp widen_form_action(conn, header, origin) do
    case get_resp_header(conn, header) do
      [policy | _] ->
        put_resp_header(
          conn,
          header,
          String.replace(policy, "form-action 'self'", "form-action 'self' " <> origin)
        )

      [] ->
        conn
    end
  end

  defp origin_of(uri) do
    with {:ok, %URI{scheme: scheme, host: host, port: port}} when scheme in ["http", "https"] <-
           URI.new(uri),
         true <- is_binary(host) and String.match?(host, ~r/\A[A-Za-z0-9.\-\[\]:]+\z/) do
      scheme <> "://" <> host <> ":" <> Integer.to_string(port)
    else
      _not_an_origin -> nil
    end
  end

  # The names of the tools the agent may get, as the door will answer it: the group's tools this
  # person may use after every rule (`MishkaAutomation.Hub.Catalog.for/2`), those that read and,
  # only for who may let an agent change things, those that change something.
  defp tools_of(caller) do
    {reads, changes} =
      caller |> Catalog.for(caller.group) |> Enum.split_with(&(&1.risk == :read))

    {names(reads), names(changes)}
  end

  # Why the agent would get no tool: `:empty` (the group has none on this site), `:rights` (this
  # person may use none of them) or `:rules` (a rule, or the Library, keeps the rest from an agent).
  defp none_why(caller) do
    names = caller.site_id |> Catalog.site_known() |> Catalog.held(caller.tool_group) |> names()

    kept =
      caller
      |> Catalog.verdicts(caller.group, names)
      |> Catalog.kept_from(names, caller.site_id)

    cond do
      names == [] -> :empty
      Enum.all?(kept, &match?({_name, :no_right}, &1)) -> :rights
      true -> :rules
    end
  end

  # Who the agent would be at the door: this person in this group, read only unless they are staff.
  defp caller(user, site_id, %Group{} = group) do
    struct!(Caller,
      user: AccessPermissions.with_permissions(user),
      site_id: site_id,
      group: group.key,
      tool_group: group,
      read_only: not Caller.staff_of?(user, site_id)
    )
  end

  defp names(tools), do: tools |> Enum.map(& &1.name) |> Enum.sort()

  defp params_of(validated) do
    %{
      "response_type" => "code",
      "code_challenge_method" => "S256",
      "client_id" => validated.client.cimd_url || validated.client.id,
      "redirect_uri" => validated.redirect_uri,
      "code_challenge" => validated.code_challenge,
      "scope" => validated.scope,
      "state" => validated.state,
      "resource" => validated.resource
    }
  end

  defp unsealed(conn, sealed) do
    case Plug.Crypto.verify(OAuth.signing_secret(), @salt, sealed, max_age: @max_age) do
      {:ok, %{} = params} ->
        {:ok, Map.merge(params, %{"response_type" => "code", "code_challenge_method" => "S256"})}

      _expired_or_forged ->
        refused(
          conn,
          400,
          gettext("This page is out of date. Start the sign-in from the agent again.")
        )
    end
  end

  defp request(user, site_id, validated, method, action) do
    %{
      server: OAuth,
      user: user,
      validated: validated,
      tenant: site_id,
      tenant_opts: [tenant: site_id],
      method: method,
      action: action
    }
  end

  defp refused(conn, status, sentence) do
    new_conn =
      conn
      |> put_status(status)
      |> put_view(html: MishkaAutomationWeb.Hub.ConsentHTML)
      |> put_layout(false)
      |> assign(:admin_css, true)
      |> assign(:page_title, gettext("Allow an agent"))
      |> render(:refused, sentence: sentence)

    {:halt, new_conn}
  end

  # Every answer is one person's, for one agent's request: a cache that kept the page (its sealed
  # request, the form's token) or a redirect with a code would hand it to the next visitor.
  defp no_store(conn, _opts), do: put_resp_header(conn, "cache-control", "no-store")

  defp joiner(uri) do
    case URI.parse(uri).query do
      nil -> "?"
      "" -> ""
      _query -> "&"
    end
  end

  defp maybe_put(map, key, value) when is_binary(value) and value != "",
    do: Map.put(map, key, value)

  defp maybe_put(map, _key, _value), do: map
end
