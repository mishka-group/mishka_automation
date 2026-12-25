# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubServerPagePartsTest do
  @moduledoc """
  One outside server's page (#66): each person's sign-in with End the sign-in, the Key tab of a
  shared-key server with its own Rotate the key window, the slow and unreachable banners with Try
  again now, the four numbers of the day, and Undo after Pause; for a site admin and a master.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.{HubCall, HubServer, HubSignIn}

  defp server!(ctx, attrs) do
    Ash.Seed.seed!(
      HubServer,
      Map.merge(
        %{
          site_id: ctx.site.id,
          name: "Tracker #{System.unique_integer([:positive])}",
          url: "https://tracker.example.com/mcp",
          auth: "oauth",
          prefix: "tracker#{System.unique_integer([:positive])}",
          health: :healthy,
          tools: [%{"name" => "list"}, %{"name" => "close"}]
        },
        attrs
      )
    )
  end

  test "the Sign-ins tab lists each person's sign-in, and End the sign-in asks first", ctx do
    server = server!(ctx, %{})

    sign_in =
      Ash.Seed.seed!(HubSignIn, %{
        site_id: ctx.site.id,
        server_id: server.id,
        user_id: ctx.site_admin.id,
        sealed_token: "sealed"
      })

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_hub(conn, :server, server, tab: "sign_ins")
      render_async(view)
      assert has_element?(view, ~s([data-testid=hub-sign-in-row][data-id="#{sign_in.id}"]))
    end

    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server, tab: "sign_ins")
    render_async(view)
    view |> element("[data-testid=hub-sign-in-end]") |> render_click()
    assert has_element?(view, "#admin-question", "cannot be taken back")
    render_submit(view, "question_confirm", %{})

    assert Ash.read!(HubSignIn, tenant: ctx.site.id, authorize?: false) == []
    refute has_element?(view, ~s([data-testid=hub-sign-in-row][data-id="#{sign_in.id}"]))
  end

  test "a shared-key server has a Key tab, and Rotate the key opens its own window", ctx do
    server = server!(ctx, %{auth: "key", key_hint: "sk-old"})
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server)

    assert has_element?(view, "[data-testid=hub-server] a", "Key")
    refute has_element?(view, "[data-testid=hub-server] a", "Sign-ins")

    view |> element("[data-testid=hub-server-head-rotate_key]") |> render_click()
    assert has_element?(view, "#hub-server-key-window")
    assert has_element?(view, "#hub-server-key-window input[type=password]")
  end

  test "a slow server says so in amber and an unreachable one in rose, each with Try again now",
       ctx do
    slow = server!(ctx, %{health: :slow, last_ms: 4200})
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, slow)
    assert has_element?(view, "[data-testid=hub-server-banner][data-tone=slow]")
    assert has_element?(view, "[data-testid=hub-server-try-again]")

    down = server!(ctx, %{health: :unreachable, failures: 3, last_error: "It did not answer."})
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, down)
    assert has_element?(view, "[data-testid=hub-server-banner][data-tone=unreachable]")

    assert has_element?(
             view,
             "[data-testid=hub-server-head-check][phx-disable-with]"
           )

    healthy = server!(ctx, %{})
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, healthy)
    refute has_element?(view, "[data-testid=hub-server-banner]")
  end

  test "a server the hub stopped calling says so, after one failure or several, and a removed one no error",
       ctx do
    for {failures, said} <- [
          {1, "It did not answer, so the hub does not call it."},
          {3, "It failed 3 times in a row, so the hub stopped calling it."}
        ] do
      server =
        server!(ctx, %{health: :unreachable, failures: failures, last_error: "Nothing there."})

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server)
      assert has_element?(view, "[data-testid=hub-server-banner]", said)
      assert has_element?(view, "[data-testid=hub-server-error]", "Nothing there.")

      gone = Ash.Seed.update!(server, %{removed_at: DateTime.utc_now(), removed_why: "Done."})
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, gone)
      assert has_element?(view, "[data-testid=hub-server-banner][data-tone=removed]", "Done.")
      refute has_element?(view, "[data-testid=hub-server-error]")
    end
  end

  test "a server whose last checks failed says how many, and after which one it is not called",
       ctx do
    for {health, failures, said} <- [
          {:slow, 4, "times in a row. Calls still go through; after"},
          {:healthy, 1, "It failed once."}
        ] do
      server =
        server!(ctx, %{health: health, last_ms: 4200, failures: failures, stop_after: 5})

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server)
      banner = "[data-testid=hub-server-banner][data-tone=failing]"

      assert has_element?(view, banner, said)
      assert has_element?(view, banner, "Its last answers failed")
      refute has_element?(view, banner, "answers slowly")
    end
  end

  test "the Overview's four numbers come from the server's calls of the day", ctx do
    server = server!(ctx, %{})

    for {outcome, ms, card} <- [
          {:ok, 100, nil},
          {:ok, 300, nil},
          {:asked, 50, Ecto.UUID.generate()}
        ] do
      Ash.Seed.seed!(HubCall, %{
        site_id: ctx.site.id,
        group: "all",
        tool: "outside:" <> server.prefix <> ":list",
        outcome: outcome,
        ms: ms,
        card_id: card
      })
    end

    Ash.Seed.seed!(HubCall, %{
      site_id: ctx.site.id,
      group: "all",
      tool: "blog:blog_post:read",
      outcome: :ok,
      ms: 9000
    })

    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server)
    render_async(view)

    assert has_element?(view, "[data-testid=hub-server-number-tools]", "2")
    assert has_element?(view, "[data-testid=hub-server-number-calls]", "3")
    assert has_element?(view, "[data-testid=hub-server-number-wait]", "150")
    assert has_element?(view, "[data-testid=hub-server-number-asked]", "1")
  end

  test "the Overview lists its last health checks with Check now, and says when there is none",
       ctx do
    now = DateTime.utc_now()

    server =
      server!(ctx, %{
        checks: [
          %{
            "at" => DateTime.to_iso8601(now),
            "outcome" => "missed",
            "ms" => nil,
            "error" => "The server did not answer within 20 seconds, so the hub gave up."
          },
          %{
            "at" => DateTime.to_iso8601(DateTime.add(now, -60)),
            "outcome" => "slow",
            "ms" => 1400,
            "error" => nil
          },
          %{
            "at" => DateTime.to_iso8601(DateTime.add(now, -120)),
            "outcome" => "answered",
            "ms" => 310,
            "error" => nil
          }
        ]
      })

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_hub(conn, :server, server)

      assert view
             |> element("[data-testid=hub-server-check][data-outcome=missed]")
             |> render() =~ "within 20 seconds"

      assert view
             |> element("[data-testid=hub-server-check][data-outcome=slow]")
             |> render() =~ words("Answered in 1,400 ms")

      assert view
             |> element("[data-testid=hub-server-check][data-outcome=answered]")
             |> render() =~ words("Answered in 310 ms")

      assert has_element?(
               view,
               "[data-testid=hub-server-checks] [data-testid=hub-server-check-now]"
             )
    end

    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server!(ctx, %{}))
    assert has_element?(view, "[data-testid=hub-server-checks-empty]")
  end

  test "Pause has Undo, which lets it run again", ctx do
    server = server!(ctx, %{})
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server)

    view |> element("[data-testid=hub-server-head-pause]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "Maintenance"})

    assert Ash.get!(HubServer, server.id, tenant: ctx.site.id, authorize?: false).health ==
             :paused

    assert has_element?(
             view,
             "[data-testid=hub-server-banner][data-tone=paused] [data-testid=hub-server-banner-why]",
             words("Paused: Maintenance")
           )

    assert has_element?(view, "[data-testid=hub-server-banner]", "2 tools are off the hub")
    assert has_element?(view, "[data-testid=hub-server-turn-on]", "Turn it on")

    view |> element("[data-role=gervaz-toast-undo]") |> render_click()
    # Undo is a message the toast sends to the page; the next render follows it.
    render(view)

    refute Ash.get!(HubServer, server.id, tenant: ctx.site.id, authorize?: false).health ==
             :paused
  end
end
