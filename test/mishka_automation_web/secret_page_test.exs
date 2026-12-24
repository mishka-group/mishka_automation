# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SecretPageTest do
  @moduledoc """
  A crash of a page a key or a secret is typed on leaves none of it in the log
  (`MishkaAutomationWeb.SecretPage`, #280): each of the six pages crashing on an event that carries
  a typed key, the Provider page crashing in the middle of a save, and a plugin that raises with the
  key in its words while the page lives on. The report still names the page, the exception and
  where it was.
  """
  # The log is captured whole and the stand-ins are shared.
  use MishkaAutomation.ConnCase, async: false

  import ExUnit.CaptureLog
  import MishkaCmsCore.Test.Admin
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.AI.Hooks.KeyCheck
  alias MishkaAutomationWeb.{Routes, SecretPage}

  # A key its field takes, so with no space, whose two encodings differ from it and from each other.
  @key "sk-test/not^a^real^key-0280"

  setup :serve_localhost!
  setup :set_req_test_to_shared

  setup %{site: site} do
    Process.flag(:trap_exit, true)
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)

    %{
      opts: [actor: admin, tenant: site.id],
      site_conn: log_in(build_conn_for_host(), admin)
    }
  end

  # Runs `crash` and answers what the node logged until the page's process is gone. The test's own
  # stand-in for the browser logs the exit it is sent, which no server does, so it is left out.
  defp crashed(view, crash) do
    {_ref, _topic, browser} = view.proxy
    quiet = fn event, _config -> if event.meta[:pid] == browser, do: :stop, else: event end
    :ok = :logger.add_primary_filter(:secret_page_browser, {quiet, nil})
    on_exit(fn -> :logger.remove_primary_filter(:secret_page_browser) end)

    log =
      capture_log([level: :debug], fn ->
        page = Process.monitor(view.pid)
        browser = Process.monitor(browser)
        crash.()
        assert_receive {:DOWN, ^page, :process, _pid, _reason}
        assert_receive {:DOWN, ^browser, :process, _pid, _reason}
      end)

    :ok = :logger.remove_primary_filter(:secret_page_browser)
    log
  end

  defp assert_hidden(log) do
    refute log =~ @key
    refute log =~ URI.encode_www_form(@key)
    refute log =~ URI.encode(@key)
    assert log =~ "a key or a secret is typed on this page"
  end

  test "a crash of any of the six pages on an event with a typed key says the page, never the key",
       ctx do
    connection =
      MishkaAutomation.create_connection!(
        %{name: "Help desk", kind: "webhook_secret", secret: "wh-first-secret-0280"},
        ctx.opts
      )

    pages = %{
      "Settings.Index" => Routes.settings_path("models"),
      "Settings.Provider" => Routes.provider_path("google"),
      "Settings.Connection" => Routes.connection_path(connection),
      "Templates.Index" => Routes.templates_path(),
      "Hub.Index" => Routes.hub_path(),
      "Hub.Server" => Routes.hub_server_path(Ash.UUID.generate())
    }

    for {page, path} <- pages do
      {:ok, view, _html} = live(ctx.site_conn, path)
      render_async(view)

      # A form's event LiveView cannot match: the message and the exception both hold its values.
      event = %Phoenix.Socket.Message{
        topic: elem(view.proxy, 1),
        event: "event",
        payload: %{"value" => "form%5Bkey%5D=" <> URI.encode_www_form(@key), "key" => @key}
      }

      log = crashed(view, fn -> send(view.pid, event) end)
      assert_hidden(log)
      assert log =~ "MatchError in MishkaAutomationWeb.Live.Admin.Dashboard.#{page}."
      assert log =~ "phoenix_live_view"
    end
  end

  test "a crash in the middle of a key's save leaves the key out of the log", ctx do
    view = key_window(ctx)
    Req.Test.stub(KeyCheck, fn _conn -> exit({:no_answer_for, @key}) end)

    view
    |> crashed(fn -> catch_exit(seal(view)) end)
    |> assert_hidden()
  end

  test "a plugin that raises with the key in its words is logged without it, and the page lives on",
       ctx do
    view = key_window(ctx)
    Req.Test.stub(KeyCheck, fn _conn -> raise "no answer for #{@key}" end)

    log = capture_log(fn -> seal(view) end)
    assert_hidden(log)
    assert log =~ "An error logged by MishkaInstaller"
    assert render(view) =~ "provider-page"
  end

  test "every event of another process, and a page's own lower levels, pass as they are" do
    crash = %{level: :error, msg: {:string, "a crash with a value"}, meta: %{domain: [:otp]}}
    assert SecretPage.log_filter(crash, nil) == crash

    note = %{
      level: :warning,
      msg: {:string, "a note"},
      meta: %{mishka_automation_secret_page: "P"}
    }

    assert SecretPage.log_filter(note, nil) == note
  end

  test "a report nobody translated yet is written again too, with arities for its arguments" do
    stacktrace = [
      {MyPage, :save, [@key, 1], [file: ~c"my_page.ex", line: 3, error_info: %{key: @key}]}
    ]

    event = %{
      level: :error,
      msg: {:report, %{reason: {%RuntimeError{message: @key}, stacktrace}, last_message: @key}},
      meta: %{domain: [:otp], mishka_automation_secret_page: "MyPage"}
    }

    hidden = SecretPage.log_filter(event, nil)
    refute inspect(hidden, limit: :infinity, printable_limit: :infinity) =~ @key
    assert %{msg: {:string, text}, meta: %{crash_reason: {%RuntimeError{}, [frame]}}} = hidden
    assert text =~ "RuntimeError in MyPage."
    assert frame == {MyPage, :save, 2, [file: ~c"my_page.ex", line: 3]}
  end

  defp key_window(ctx) do
    {:ok, view, _html} = live(ctx.site_conn, Routes.provider_path("google"))
    render_async(view)
    view |> element("[data-testid=provider-add]") |> render_click()
    view
  end

  defp seal(view),
    do:
      view
      |> form("#provider-key-form-1-form")
      |> render_submit(%{"form" => %{"key" => @key}})
end
