# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.DeckOrderTest do
  @moduledoc """
  The order of the waiting deck (`MishkaAutomation.Resources.Calculations.DeckGroup`) for a person
  with seventy old cards: what was given to them, what somebody waits for right now, what ends, and
  the rest, each as they came. The page and the Overview read the same order, and a
  card that comes in first leaves the open one where it is.
  """
  # The engine's Jido processes share the sandbox.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomationWeb.Overview

  @path "/admin/dashboard/automation/decisions"

  setup :serve_localhost!
  setup :automation_site

  setup %{site: site, admin: admin} = ctx do
    ctx = Map.put(ctx, :opts, actor: admin, tenant: site.id)
    run!(ctx, "First")
    [card] = MishkaAutomation.deck_waiting!(ctx.opts)
    old = for n <- 1..70, do: %{title: "Note #{n}", until: nil, inserted_at: ago(card, 100 - n)}
    seed!(card, old)

    %{card: card, opts: ctx.opts, conn: log_in(build_conn_for_host(), admin)}
  end

  # A workflow that asks a person and then answers its caller, started once by `kind`.
  defp run!(ctx, name, kind \\ :person) do
    ask = %{"prompt" => "Send it?", "answered_by" => ["permission:admin:dashboard:automation:*"]}

    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "ask", "name" => "Ask"}, %{"key" => "tell", "name" => "Tell"}],
      "steps" => [
        step("ask", "approval", "Approve #{name}", ask),
        step("tell", "flow.answer", "Tell it", %{"values" => %{"ok" => "yes"}})
      ],
      "pipes" => [%{"from" => "ask", "to" => "tell", "on" => "approved"}]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    if kind != :person, do: Ash.Seed.update!(run, %{started_by_kind: kind})
    drain()
    run
  end

  defp step(id, type, name, settings),
    do: %{"id" => id, "group" => id, "type" => type, "name" => name, "settings" => settings}

  defp ago(card, hours), do: DateTime.add(card.inserted_at, -hours, :hour)

  defp seed!(card, changes) do
    rows =
      for change <- changes do
        fresh = %{id: Ash.UUIDv7.generate(), key: "copy-#{System.unique_integer([:positive])}"}
        Generator.past_card(card, Map.merge(fresh, change))
      end

    assert Generator.seed_all(rows) == length(rows)
  end

  defp titles(cards), do: Enum.map(cards, & &1.title)

  defp shown(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=deck-card]")
    |> LazyHTML.attribute("data-card")
  end

  defp open_card(view) do
    [id] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=chosen-card]")
      |> LazyHTML.attribute("id")

    String.replace_prefix(id, "chosen-", "")
  end

  test "given to me, waited for now, with an end, the rest: each as they came", ctx do
    %{card: card, admin: admin} = ctx
    caller = Map.put(card.decision, "caller", true)
    coding = Map.put(card.decision, "extension", MishkaAutomation.Coding.plugin())

    seed!(card, [
      %{title: "Given later", until: nil, given_to_id: admin.id, inserted_at: ago(card, -2)},
      %{title: "Given", given_to_id: admin.id, inserted_at: ago(card, -1)},
      %{title: "Called", decision: caller, inserted_at: ago(card, -3)},
      %{title: "Coding", decision: coding, until: nil, inserted_at: ago(card, -4)},
      %{title: "Ends soon", until: ago(card, -6), inserted_at: ago(card, -5)}
    ])

    order = [
      "Given",
      "Given later",
      "Called",
      "Coding",
      card.title,
      "Ends soon",
      "Note 1",
      "Note 2"
    ]

    assert ctx.opts |> MishkaAutomation.deck_waiting!() |> titles() |> Enum.take(8) == order

    assert {:ok, %{cards: cards}} = Overview.Page.waiting(admin)
    assert titles(cards) == Enum.take(order, 3)

    # Another person reads the given ones as anybody's.
    other =
      create_admin("other-#{System.unique_integer([:positive])}@example.com", ctx.site.id, [
        "admin:dashboard:automation:*"
      ])

    assert [actor: other, tenant: ctx.site.id]
           |> MishkaAutomation.deck_waiting!()
           |> titles()
           |> Enum.take(5) ==
             ["Called", "Coding", card.title, "Given", "Ends soon"]
  end

  test "a card knows whether who called its run still waits for the answer", ctx do
    decision = fn name ->
      ctx.opts |> MishkaAutomation.deck_waiting!() |> Enum.find(&(&1.title == "Approve " <> name))
    end

    refute decision.("First").decision["caller"]

    run!(ctx, "Called", :webhook)
    assert decision.("Called").decision["caller"] == true
    assert ctx.opts |> MishkaAutomation.deck_waiting!() |> titles() |> hd() == "Approve Called"
  end

  test "a card given to me comes in first and leaves the open card open", ctx do
    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    assert length(shown(view)) == 50
    assert open_card(view) == ctx.card.id

    run!(ctx, "Second")

    second =
      ctx.opts |> MishkaAutomation.deck_waiting!() |> Enum.find(&(&1.title == "Approve Second"))

    giver = create_admin("giver@example.com", ctx.site.id, ["admin:dashboard:automation:*"])

    assert {:ok, _given} =
             MishkaAutomation.Scope.update(second, :give, %{to_id: ctx.admin.id}, giver)

    render_async(view)
    assert hd(shown(view)) == second.id
    assert open_card(view) == ctx.card.id

    # With nothing open yet, the first is.
    {:ok, again, _html} = live(ctx.conn, @path)
    render_async(again)
    assert open_card(again) == second.id
  end
end
