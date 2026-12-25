# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubClientEndTest do
  @moduledoc """
  The end of a client on One client (#182): an agent's sign-in is ended after a question, and a
  revoked client is let connect again, a key as a fresh key filled from the old one, an agent by
  its person signing in again; for a site admin of the site and a master.
  """
  use MishkaAutomation.Test.HubPageCase

  require Ash.Query

  alias MishkaAutomation.HubClient
  alias MishkaAutomationWeb.Routes

  setup ctx do
    agent =
      Ash.Seed.seed!(HubClient, %{
        site_id: ctx.site.id,
        kind: :agent,
        name: "Desk agent",
        group: "read",
        read_only: true,
        user_id: ctx.site_admin.id,
        sign_in: Ash.UUIDv7.generate(),
        ends_at: DateTime.add(DateTime.utc_now(), 30, :day)
      })

    %{agent: agent}
  end

  describe "End the sign-in of an agent" do
    test "asks first, then the agent is ended and its next call refused", ctx do
      for conn <- [ctx.site_admin_conn, ctx.master_conn] do
        agent = fresh_agent!(ctx)
        {:ok, view, _html} = open_hub(conn, :client, agent)

        refute has_element?(view, "[data-testid=hub-client-head-revoke]")
        view |> element("[data-testid=hub-client-head-end_sign_in]") |> render_click()
        assert has_element?(view, "#admin-question", "signs in again")
        refute has_element?(view, "#admin-question", "cannot be taken back")
        assert reload(agent).revoked_at == nil

        render_submit(view, "question_confirm", %{})

        ended = reload(agent)
        assert %DateTime{} = ended.revoked_at
        assert unmarked(ended.revoked_why) == "The sign-in was ended on the hub page"
        assert has_element?(view, "[data-testid=hub-client-state]", "Revoked")
        refute has_element?(view, "[data-testid=hub-client-head-end_sign_in]")
      end
    end

    test "a key has Revoke, not End the sign-in", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key)

      assert has_element?(view, "[data-testid=hub-client-head-revoke]")
      refute has_element?(view, "[data-testid=hub-client-head-end_sign_in]")
    end
  end

  describe "Let it connect again" do
    test "a revoked key opens a new key filled from the old one, shown once", ctx do
      for conn <- [ctx.site_admin_conn, ctx.master_conn] do
        old = revoke!(hub_key!(ctx, name: "nightly-#{System.unique_integer([:positive])}"))
        {:ok, view, _html} = open_hub(conn, :client, old)

        refute has_element?(view, "[data-testid=hub-client-head-rotate]")
        view |> element("[data-testid=hub-client-head-connect_again]") |> render_click()
        assert has_element?(view, "#hub-key-window input[value='#{old.name}']")

        assert has_element?(
                 view,
                 "#hub-key-window",
                 "It starts on the old key's MCP. You may pick another one."
               )

        view |> element("#hub-key-window form") |> render_submit()

        assert "mhub_" <> _rest =
                 view |> element("[data-testid=hub-key-token]") |> render() |> clear_key()

        made =
          HubClient
          |> Ash.Query.filter(name == ^old.name and id != ^old.id)
          |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

        assert {made.user_id, made.group, made.read_only, made.calls_a_minute, made.revoked_at} ==
                 {old.user_id, old.group, old.read_only, old.calls_a_minute, nil}

        assert %DateTime{} = reload(old).revoked_at

        view |> element("[data-testid=hub-key-done]") |> render_click()
        assert_redirect(view, Routes.hub_client_path(made.id))
      end
    end

    test "a revoked agent is told to sign in again from the agent", ctx do
      agent = revoke!(ctx.agent)
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, agent)

      view |> element("[data-testid=hub-client-head-connect_again]") |> render_click()
      assert render(view) =~ words("signs in again from the agent")
      refute has_element?(view, "#hub-key-window")
    end

    test "a live client has no Let it connect again", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key)
      refute has_element?(view, "[data-testid=hub-client-head-connect_again]")
    end
  end

  defp fresh_agent!(ctx) do
    Ash.Seed.seed!(HubClient, %{
      site_id: ctx.site.id,
      kind: :agent,
      name: "Agent #{System.unique_integer([:positive])}",
      group: "read",
      read_only: true,
      user_id: ctx.site_admin.id,
      sign_in: Ash.UUIDv7.generate(),
      ends_at: DateTime.add(DateTime.utc_now(), 30, :day)
    })
  end

  defp revoke!(client) do
    client
    |> Ash.Changeset.for_update(:revoke, %{why: "Gone"},
      tenant: client.site_id,
      authorize?: false
    )
    |> Ash.update!()
  end

  defp clear_key(html), do: html |> LazyHTML.from_fragment() |> LazyHTML.text() |> String.trim()

  defp reload(client),
    do: Ash.get!(HubClient, client.id, tenant: client.site_id, authorize?: false)
end
