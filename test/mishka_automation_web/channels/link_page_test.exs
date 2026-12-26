# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Channels.LinkPageTest do
  @moduledoc """
  The page of a site where a person gets a link code of their own with one for whoever has it (#48,
  `MishkaAutomationWeb.Channels.LinkController`).
  """

  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Chat
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.ChannelIdentity
  alias MishkaCmsCoreWeb.ReturnTo

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    chat = connect_chat!(ctx)
    {:ok, row} = make_code(chat, nil, ctx.admin, %{uses: 5})
    person = create_user_with_permissions!([], site_id: ctx.site.id, email: "lena@shop.test")
    %{chat: chat, code: row.__metadata__.code, person: person}
  end

  defp page(conn, code), do: get(conn, "/automation/link?" <> URI.encode_query(%{"code" => code}))

  # As a browser sends the form of `page`, with the token in it.
  defp sent(page, code) do
    [token] =
      page
      |> html_response(page.status)
      |> LazyHTML.from_document()
      |> LazyHTML.query("input[name=_csrf_token]")
      |> LazyHTML.attribute("value")

    build_conn_for_host()
    |> Plug.Test.recycle_cookies(page)
    |> post("/automation/link", %{"_csrf_token" => token, "code" => code})
  end

  defp part(conn, name) do
    conn
    |> html_response(conn.status)
    |> LazyHTML.from_document()
    |> LazyHTML.query("[data-link=#{name}]")
    |> LazyHTML.text()
    |> unmarked()
    |> String.trim()
  end

  test "who is not signed in signs in first and comes back with the code", ctx do
    page = page(build_conn_for_host(), ctx.code)
    assert [sign_in] = get_resp_header(page, "location")
    assert String.starts_with?(sign_in, "/auth")
    %{"return_to" => signed} = sign_in |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

    assert ReturnTo.verify(MishkaAutomation.TestEndpoint, signed) ==
             "/automation/link?code=" <> ctx.code
  end

  test "a person with no right in the admin gets a code of their own, which links only them",
       ctx do
    page = build_conn_for_host() |> log_in(ctx.person) |> page(ctx.code)
    assert part(page, "form") =~ "lena@shop.test"
    assert get_resp_header(page, "cache-control") == ["no-store"]

    answer = sent(page, ctx.code)
    assert part(answer, "own") =~ "/link "
    own = part(answer, "code")
    assert own != ctx.code
    assert get_resp_header(answer, "cache-control") == ["no-store"]

    say(ctx.chat, "/link " <> own)
    drain()

    assert [%{user_id: user_id}] =
             Ash.read!(ChannelIdentity, tenant: ctx.site.id, authorize?: false)

    assert user_id == ctx.person.id
  end

  test "a wrong code says so on the form, and opening the page asks nothing of a code", ctx do
    conn = build_conn_for_host() |> log_in(ctx.person)
    page = page(conn, "<b>nothing</b>")
    assert part(page, "wrong") == ""

    answer = sent(page, "<b>nothing</b>")
    assert answer.status == 422
    assert part(answer, "wrong") =~ "This code does not work."
    refute html_response(answer, 422) =~ "<b>nothing"
  end

  test "a person of another site finds nothing here", ctx do
    far = create_user_with_permissions!([], site_id: create_site!().id)
    page = build_conn_for_host() |> log_in(far) |> page(ctx.code)
    assert page.status in [302, 404]
    refute part_or_none(page) =~ "Get my own code"
  end

  defp part_or_none(%{status: 302}), do: ""
  defp part_or_none(page), do: part(page, "none")
end
