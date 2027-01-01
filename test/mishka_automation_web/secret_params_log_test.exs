# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SecretParamsLogTest do
  @moduledoc """
  A typed key or secret is in no log line, whatever the host's `:filter_parameters`, Phoenix's
  default `["password"]` included: every page a key or a secret is typed on logs none of its
  events (`log: false`), so the Provider page's key window and One connection's secret window
  change and save with the value in no line, even at the debug level.
  """
  # It sets the log level and Phoenix's filter, which every test sees.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Test.AI
  alias MishkaAutomationWeb.Live.Admin.Dashboard
  alias MishkaAutomationWeb.Routes

  @pages [
    Dashboard.Settings.Provider,
    Dashboard.Settings.Index,
    Dashboard.Settings.Connection,
    Dashboard.Templates.Index,
    Dashboard.Hub.Index,
    Dashboard.Hub.Server,
    Dashboard.Channels.Connect
  ]

  setup :serve_localhost!
  setup :set_req_test_to_shared

  setup %{site: site} do
    filter = Application.get_env(:phoenix, :filter_parameters)
    level = Logger.level()

    on_exit(fn ->
      Application.put_env(:phoenix, :filter_parameters, filter)
      Logger.configure(level: level)
    end)

    Application.put_env(:phoenix, :filter_parameters, ["password"])
    AI.plug_stand_in()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    %{admin: admin, site_conn: log_in(build_conn_for_host(), admin)}
  end

  defp logged(fun) do
    Logger.configure(level: :debug)
    log = ExUnit.CaptureLog.capture_log([level: :debug], fun)
    Logger.configure(level: :warning)
    log
  end

  test "every page a key or a secret is typed on logs none of its events" do
    for page <- @pages, do: assert(%{log: false} = page.__live__(), inspect(page))
  end

  test "the key window changes and saves a key with it in no log line", ctx do
    key = "gk-test-not-a-real-key-0864"
    short = "gk-0864"
    {:ok, view, _html} = live(ctx.site_conn, Routes.provider_path("google"))
    render_async(view)
    view |> element("[data-testid=provider-add]") |> render_click()

    log =
      logged(fn ->
        view
        |> form("#provider-key-form-1-form")
        |> render_change(%{"form" => %{"key" => key}})

        view
        |> form("#provider-key-form-1-form")
        |> render_submit(%{"form" => %{"key" => short}})
        |> unmarked()
        |> Kernel.=~("This looks too short for a key.")
        |> assert()
      end)

    assert log =~ "QUERY OK"
    refute log =~ "HANDLE EVENT"
    refute log =~ key
    refute log =~ short
  end

  test "One connection's secret window seals a secret with it in no log line", ctx do
    connection =
      MishkaAutomation.create_connection!(
        %{name: "Help desk", kind: "webhook_secret", secret: "wh-first-secret-0865"},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    secret = "wh-new-secret-not-real-0866"
    {:ok, view, _html} = live(ctx.site_conn, Routes.connection_path(connection))
    view |> element("[data-testid=connection-secret]") |> render_click()

    log =
      logged(fn ->
        view
        |> form("#connection-secret-form-1-form")
        |> render_change(%{"form" => %{"secret" => secret}})

        view
        |> form("#connection-secret-form-1-form")
        |> render_submit(%{"form" => %{"secret" => secret, "reason" => "Rotated"}})

        render(view)
      end)

    assert log =~ "QUERY OK"
    refute log =~ "HANDLE EVENT"
    refute log =~ secret
  end
end
