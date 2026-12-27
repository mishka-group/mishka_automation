# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.KeyGoneTest do
  @moduledoc """
  A waiting card ends with the key or the sign-in that asked it
  (`MishkaAutomation.Hub.AskedCard.client_gone/2`): only that client can fetch the answer, so a yes
  would run nothing.
  """
  # The test's tools are a plugin on a global event.
  use MishkaAutomation.ConnCase, async: false
  use MishkaAutomation.Test.HubToolCase

  import MishkaAutomation.Dev.Generator, only: [coding_machine: 1]
  import MishkaAutomation.Test.Factory, only: [create_project!: 2]
  import MishkaAutomation.Test.Hub, only: [hub_key!: 1]
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.Hub.{AskedCard, Call}
  alias MishkaAutomation.{HubCall, HubClient, Scope, Wait}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.HubLedgerActions
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.Actions
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @moduletag :capture_log
  @entries "hub_ledger:entry:read"
  @path "/admin/dashboard/automation/decisions"

  setup :serve_localhost!

  setup %{site: site} do
    :ok = plug_in(Actions.event(), HubLedgerActions)
    :ok = MishkaCmsCore.Install.Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    {:ok, _policy} = StandIns.set_tool_policy(admin, site.id, Tools.of(@entries), :ask)
    ctx = %{site: site, admin: admin}
    Map.put(ctx, :key, key!(ctx, "prices"))
  end

  defp key!(ctx, name),
    do:
      hub_key!(name: name, group: "dev", read_only: false, actor: ctx.admin, tenant: ctx.site.id)

  defp sign_in!(ctx),
    do:
      Ash.Seed.seed!(HubClient, %{
        site_id: ctx.site.id,
        kind: :agent,
        name: "Desk agent",
        group: "dev",
        read_only: false,
        user_id: ctx.admin.id,
        sign_in: Ash.UUIDv7.generate(),
        ends_at: DateTime.add(DateTime.utc_now(), 30, :day)
      })

  defp hub(ctx, client),
    do:
      caller(ctx.admin, ctx.site.id,
        group: "dev",
        read_only: false,
        client_id: client.id,
        client_name: client.name
      )

  defp asked!(ctx, client) do
    assert {:asked, asked} = ctx |> hub(client) |> call_tool(@entries)
    asked
  end

  defp revoke!(client, actor),
    do: {:ok, _client} = Scope.update(client, :revoke, %{why: "Lost laptop"}, actor)

  defp run_out!(client),
    do: Ash.Seed.update!(client, %{ends_at: DateTime.add(DateTime.utc_now(), -1, :second)})

  defp card(ctx, %{card: id}), do: Ash.get!(Wait, id, authorize?: false, tenant: ctx.site.id)
  defp call(ctx, %{call: id}), do: Ash.get!(HubCall, id, authorize?: false, tenant: ctx.site.id)

  defp yes(card, actor),
    do: Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, actor)

  defp open(ctx, id) do
    {:ok, view, _html} =
      live(
        log_in(build_conn_for_host(), ctx.admin),
        if(id, do: @path <> "?card=" <> id, else: @path)
      )

    render_async(view)
    view
  end

  # Opens the page on a card that ends as it is read: the page hears that and reads once more.
  defp open_ending(ctx, id) do
    ref = watch_telemetry([LivePage.settled_event()])
    view = open(ctx, id)
    assert_receive {_event, ^ref, _measurements, _metadata}
    render_async(view)
    view
  end

  test "a revoked key's questions end with it, those of the person's other key wait on", ctx do
    first = asked!(ctx, ctx.key)
    second = asked!(ctx, ctx.key)
    other = asked!(ctx, key!(ctx, "stock"))
    revoke!(ctx.key, ctx.admin)

    for asked <- [first, second] do
      assert %{state: :cancelled, decision: %{"gone" => %{"key" => "revoked"}}} = card(ctx, asked)
      assert %{outcome: :refused, reason: "client_gone", pending: nil} = call(ctx, asked)
    end

    assert %{state: :open} = card(ctx, other)
    assert {:error, _ended} = ctx |> card(first) |> yes(ctx.admin)

    view = open(ctx, first.card)
    assert has_element?(view, "[data-testid=drawer-gone]", "The key this agent used was revoked")
    refute has_element?(view, "[data-testid=chosen-approve]")
  end

  test "a card that ends while it is open says so in its place, and why", ctx do
    asked = asked!(ctx, ctx.key)
    view = open(ctx, asked.card)
    assert has_element?(view, "[data-testid=chosen-approve]")

    ref = watch_telemetry([LivePage.settled_event()])
    revoke!(ctx.key, ctx.admin)
    assert_receive {_event, ^ref, _measurements, _metadata}
    render_async(view)

    # At every width: on a wide screen too.
    assert has_element?(
             view,
             "[data-testid=ended-card]:not([class*=hidden]) [data-testid=drawer-gone]",
             "The key this agent used was revoked"
           )

    refute has_element?(view, "[data-testid=chosen-approve]")
    refute has_element?(view, "[data-testid=card-none]")
  end

  test "each ended card's row says its own reason", ctx do
    reasons = [
      %{"gone" => %{"key" => "revoked"}},
      %{"gone" => %{"key" => "sign_in"}},
      %{"gone" => %{"key" => "ended"}},
      %{"gone" => %{"person" => true}},
      %{"gone" => %{"server" => "Shop server"}},
      %{"withdrawn" => %{"why" => "The offer was closed"}},
      %{"withdrawn" => %{}}
    ]

    cards =
      for reason <- reasons do
        %{decision: decision} = card = card(ctx, asked!(ctx, ctx.key))

        Ash.Seed.update!(card, %{
          state: :cancelled,
          until: DateTime.utc_now(),
          decision: Map.merge(decision, reason)
        })
      end

    {:ok, view, _html} =
      live(log_in(build_conn_for_host(), ctx.admin), @path <> "?tab=expired")

    render_async(view)

    said =
      for card <- cards do
        why = card |> Card.gone_text() |> unmarked()
        assert text(view, "#row-#{card.id} [data-testid=card-gone]") == why
        refute text(view, "#row-#{card.id}") =~ "its server is gone"
        why
      end

    assert Enum.uniq(said) == said
  end

  test "a card that is not here leads to the ended ones, whatever became of it", ctx do
    ended = asked!(ctx, ctx.key)
    revoke!(ctx.key, ctx.admin)
    view = open(ctx, Ash.UUIDv7.generate())
    assert has_element?(view, "[data-testid=card-none]", "This card is not here")
    view |> element("[data-testid=card-none-switch]", "See what expired") |> render_click()
    assert_patch(view)
    render_async(view)
    assert has_element?(view, "#row-#{ended.card}", "wants to")
  end

  defp text(view, selector),
    do:
      view
      |> element(selector)
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> unmarked()
      |> String.trim()

  test "so do those of a sign-in that is ended", ctx do
    agent = sign_in!(ctx)
    asked = asked!(ctx, agent)
    revoke!(agent, ctx.admin)
    assert %{state: :cancelled, decision: %{"gone" => %{"key" => "sign_in"}}} = card(ctx, asked)
    view = open(ctx, asked.card)

    assert has_element?(
             view,
             "[data-testid=drawer-gone]",
             "The sign-in this agent used was ended"
           )
  end

  test "an answer given before stands", ctx do
    asked = asked!(ctx, ctx.key)
    assert {:ok, _answered} = ctx |> card(asked) |> yes(ctx.admin)
    revoke!(ctx.key, ctx.admin)
    assert %{state: :answered} = card(ctx, asked)
  end

  test "a key that ran out ends its questions once a person opens one, or says yes to it", ctx do
    asked = asked!(ctx, ctx.key)
    run_out!(ctx.key)
    assert %{state: :open} = card(ctx, asked)

    view = open_ending(ctx, asked.card)
    assert has_element?(view, "[data-testid=drawer-gone]", "The key this agent used has ended")
    assert %{state: :cancelled} = card(ctx, asked)

    # A new key for the same client reads why.
    assert {:refused, :client_gone} = ctx |> hub(ctx.key) |> Call.status(asked.call)

    # Without a card in the address the page chooses one, and meets the ended key the same way.
    chosen = key!(ctx, "chosen")
    asked = asked!(ctx, chosen)
    run_out!(chosen)
    refute ctx |> open_ending(nil) |> has_element?("[data-testid=chosen-approve]")
    assert %{state: :cancelled} = card(ctx, asked)

    late = key!(ctx, "late")
    asked = asked!(ctx, late)
    run_out!(late)
    assert {:error, error} = ctx |> card(asked) |> yes(ctx.admin)
    assert Exception.message(error) =~ "The key this agent used has ended"
    assert %{state: :cancelled, answer: nil} = card(ctx, asked)
  end

  test "the client of a machine that may be paired again only pauses, and its questions wait",
       ctx do
    asked = asked!(ctx, ctx.key)
    ended = run_out!(ctx.key)

    who = [actor: ctx.admin, tenant: ctx.site.id]
    project = create_project!(%{name: "Shop"}, who)

    ([kind: :runner, project_ids: [project.id]] ++ who)
    |> coding_machine()
    |> Ash.Generator.generate()
    |> Ash.Seed.update!(%{hub_client_id: ended.id, client_ended_from: ctx.key.ends_at})

    refute ctx |> card(asked) |> AskedCard.key_over?()
    assert %{state: :open} = card(ctx, asked)
    assert ctx |> open(asked.card) |> has_element?("[data-testid=chosen-approve]")
  end
end
