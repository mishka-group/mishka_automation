# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Channels.LinkController do
  @moduledoc """
  Where a person of the site gets a link code of their own with one that was made for whoever has it (#48, #60):
  `GET` and `POST /automation/link` on the site's own address, in the host's browser pipeline (the site from the
  host, the signed-in person from the session, CSRF on the form).

  `GET` shows the form, with the `code` of the address in it, and asks nothing of it. Nobody signed in goes to
  the site's sign-in page first, which comes back here. `POST` spends one use of the code
  (`MishkaAutomation.Channels.People.claim/3`) and shows, once, a code of 15 minutes that links only whoever is
  signed in, with what to do with it in the chat.

  The person's own code goes from the site to the chat and never the other way. A page that linked the chat
  account behind an address would let anybody who sends that address around be taken for whoever opens it.

  No answer is kept by a cache, and Phoenix writes no line with the parameters (`log: false` on the routes).
  """

  use Phoenix.Controller, formats: [:html]
  use Gettext, backend: MishkaCmsCore.Gettext

  import Plug.Conn

  alias MishkaAutomation.Channels.{Accounts, People}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Runtime.Languages
  alias MishkaCmsCore.Runtime.Plugs.SiteLookupPlug
  alias MishkaCmsCoreWeb.ReturnTo

  plug(:no_store)

  @doc "`GET /automation/link`: the form."
  def show(conn, params) do
    case person(conn) do
      {:ok, user, _site_id} -> form(conn, user, typed(params["code"]), nil)
      {:halt, new_conn} -> new_conn
    end
  end

  @doc "`POST /automation/link`: a code of their own, or why there is none."
  def claim(conn, params) do
    case person(conn) do
      {:ok, user, site_id} -> claimed(conn, user, site_id, typed(params["code"]))
      {:halt, new_conn} -> new_conn
    end
  end

  defp claimed(conn, user, site_id, code) do
    case People.claim(site_id, code, user) do
      {:ok, row, account} -> own(conn, user, row, account)
      {:error, why} -> conn |> put_status(422) |> form(user, code, said(why))
    end
  end

  defp typed(code) when is_binary(code), do: code |> String.trim() |> String.slice(0, 64)
  defp typed(_none), do: ""

  defp person(conn) do
    case {conn.assigns[:current_site], conn.assigns[:current_user]} do
      {%{id: site_id}, nil} ->
        sign_in = SiteLookupPlug.auth_address(get_session(conn, Languages.session()), site_id)
        code = conn.query_params["code"]
        here = Routes.link_path(code)
        {:halt, conn |> redirect(to: ReturnTo.returning(sign_in, here)) |> halt()}

      {%{id: site_id}, %{site_id: of} = user} when is_nil(of) or of == site_id ->
        {:ok, user, site_id}

      _no_site_or_of_another ->
        {:halt, conn |> put_status(404) |> page(:none, [])}
    end
  end

  defp form(conn, user, code, wrong),
    do:
      page(conn, :form,
        user: user,
        code: code,
        wrong: wrong,
        site: conn.assigns.current_site,
        action: Routes.link_path(nil)
      )

  defp own(conn, user, row, account) do
    {:ok, platform} = Accounts.platform(account)
    code = row.__metadata__.code
    hint = platform.link_hint(code, Accounts.value(account, platform, nil))

    page(conn, :own,
      user: user,
      site: conn.assigns.current_site,
      code: code,
      hint: hint,
      platform: platform.info().label,
      until: row.until
    )
  end

  defp said(:wrong),
    do: gettext("This code does not work. Ask whoever gave it to you for a new one.")

  defp said(:too_many), do: gettext("Too many codes that do not work. Try again in an hour.")

  defp page(conn, template, assigns) do
    conn
    |> put_view(html: MishkaAutomationWeb.Channels.LinkHTML)
    |> put_layout(false)
    |> assign(:admin_css, true)
    |> assign(:page_title, gettext("Link your chat account"))
    |> render(template, assigns)
  end

  defp no_store(conn, _opts), do: put_resp_header(conn, "cache-control", "no-store")
end
