# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TestEndpoint do
  @moduledoc """
  The endpoint this extension's suite runs against, doing two jobs at once:

    * it carries the test's HTTP request to `MishkaAutomation.TestRouter`, and
    * it is what every resource broadcasts through on write, because `config/config.exs` names it as
      `config :mishka_cms_core, endpoint: …` — the setting each `pub_sub do module … end` reads.

  Its parsers list the hub's own (`MishkaAutomationWeb.Hub.BodyParser`) before `:json`, as the
  CMS's endpoint should (TODO.md, "host body parser"). Everything else the CMS's real endpoint carries (static assets, the CMS's own plugs) belongs to
  the host.

  Test-only: Mix does not compile a path dependency's `test/support`, so the CMS never sees this
  module, and `mix.exs` keeps `test` out of the hex `files:` list.
  """

  use Phoenix.Endpoint, otp_app: :mishka_automation

  # The admin LiveViews mount over a session, so the browser pipeline needs one to fetch.
  @session_options [
    store: :cookie,
    key: "_mishka_automation_test_key",
    signing_salt: "automation-test",
    same_site: "Lax"
  ]

  socket("/live", Phoenix.LiveView.Socket, websocket: [connect_info: [session: @session_options]])

  plug(Plug.Parsers,
    parsers: [
      :urlencoded,
      :multipart,
      MishkaAutomationWeb.Hub.BodyParser,
      {:json, length: 10_000_000}
    ],
    pass: ["*/*"],
    json_decoder: Jason,
    body_reader: {MishkaCmsCore.Runtime.Plugs.RawBody, :read_body, []}
  )

  plug(Plug.MethodOverride)
  plug(Plug.Session, @session_options)
  plug(Plug.Head)
  plug(MishkaAutomation.TestRouter)
end
