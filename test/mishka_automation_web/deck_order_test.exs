# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.DeckOrderTest do
  @moduledoc """
  The order of the waiting deck (`MishkaAutomation.Resources.Calculations.DeckGroup`) for a person
  with seventy old cards: their own before those they only see, and in each what is urgent, what somebody
  waits for right now, what ends, the one that ends soonest first, and the rest as they came. The page and the Overview read the same order, and a
  card that comes in first leaves the open one where it is.
  """
  # The engine's Jido processes share the sandbox.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Decisions.Index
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

  test "given to me, waited for now, what ends soonest, the rest as they came", ctx do
    %{card: card, admin: admin} = ctx
    caller = Map.put(card.decision, "caller", true)
    coding = Map.put(card.decision, "extension", MishkaAutomation.Coding.plugin())

    seed!(card, [
      %{title: "Given later", until: nil, given_to_id: admin.id, inserted_at: ago(card, -2)},
      %{title: "Given", given_to_id: admin.id, inserted_at: ago(card, -1)},
      %{title: "Called", decision: caller, inserted_at: ago(card, -3)},
      %{title: "Coding", decision: coding, until: nil, inserted_at: ago(card, -4)},
      %{title: "Ends soon", until: ago(card, -6), inserted_at: ago(card, -5)},
      %{title: "Ends sooner", until: ago(card, -5), inserted_at: ago(card, -4)}
    ])

    order = [
      "Given",
      "Given later",
      "Called",
      "Coding",
      "Ends sooner",
      "Ends soon",
      card.title,
      "Note 1"
    ]

    assert ctx.opts |> MishkaAutomation.deck_waiting!() |> titles() |> Enum.take(8) == order

    assert {:ok, %{cards: cards}} = Overview.Page.waiting(admin)
    assert titles(cards) == Enum.take(order, 3)

    # For another person the given ones are somebody else's, after all that names them too.
    other =
      create_admin("other-#{System.unique_integer([:positive])}@example.com", ctx.site.id, [
        "admin:dashboard:automation:*"
      ])

    theirs = titles(MishkaAutomation.deck_waiting!(actor: other, tenant: ctx.site.id))
    assert Enum.take(theirs, 5) == ["Called", "Coding", "Ends sooner", "Ends soon", card.title]
    assert ["Given later", "Given" | _theirs] = Enum.reverse(theirs)
  end

  test "a card the person can only read comes last, one of a master's agent for a site's admin",
       ctx do
    %{card: card, admin: admin} = ctx

    master =
      create_admin("master-#{System.unique_integer([:positive])}@example.com", nil, ["*"])

    acts = fn person, held ->
      %{
        purpose: :hub,
        decision: %{"tool" => "blog:post:update", "acts_as" => person.id},
        acts_with: held,
        until: ago(card, -5),
        inserted_at: ago(card, 500)
      }
    end

    seed!(card, [
      acts.(master, ["*"]),
      acts.(admin, []),
      %{
        decision: Map.put(card.decision, "not_by", admin.id),
        until: ago(card, -4),
        inserted_at: ago(card, 400)
      }
    ])

    cards =
      MishkaAutomation.deck_waiting!(
        [load: [hub_lock: Audience.args(admin), deck_group: Audience.args(admin)]] ++ ctx.opts
      )

    assert %{purpose: :hub, hub_lock: :none, deck_group: 3} = hd(cards)

    assert [last, %{hub_lock: :master_only, deck_group: 11} | _before] = Enum.reverse(cards)
    assert %{deck_group: 11, decision: %{"not_by" => _id}} = last

    # The master can answer both agents' cards, so neither is last for them.
    for_master = MishkaAutomation.deck_waiting!(actor: master, tenant: ctx.site.id)
    assert [%{purpose: :hub}, %{purpose: :hub} | _rest] = for_master

    at = length(cards) - 1
    deck = Index.deck(admin, card.site_id, "waiting", last.id, 0)
    assert deck.beyond == %{before: at, next: hd(cards).id}
  end

  test "a card about a master's own notebook stands with those a site's admin can only read",
       ctx do
    %{card: card, admin: admin} = ctx

    master =
      create_admin("master-#{System.unique_integer([:positive])}@example.com", nil, ["*"])

    own = fn hours, changes ->
      decision = %{
        "tool" => "knowledge.save",
        "acts_as" => master.id,
        "own" => "true",
        "about" => %{"id" => Ash.UUIDv7.generate()}
      }

      Map.merge(
        %{purpose: :hub, decision: decision, acts_with: ["*"], inserted_at: ago(card, hours)},
        changes
      )
    end

    seed!(card, [
      own.(300, %{until: ago(card, -5)}),
      own.(200, %{until: nil, given_to_id: admin.id}),
      own.(100, %{until: ago(card, -9), acts_with: nil}),
      %{
        decision: Map.put(card.decision, "not_by", admin.id),
        until: ago(card, -4),
        inserted_at: ago(card, 250)
      }
    ])

    load = [hub_lock: Audience.args(admin), deck_group: Audience.args(admin)]
    deck = MishkaAutomation.deck_waiting!([load: load] ++ ctx.opts)
    assert [fourth, third, second, first | _before] = Enum.reverse(deck)
    last = [first, second, third, fourth]

    # As they came, whoever they were given to and whenever they end.
    assert Enum.map(last, &DateTime.diff(card.inserted_at, &1.inserted_at, :hour)) ==
             [300, 250, 200, 100]

    assert Enum.map(last, & &1.deck_group) == [11, 11, 11, 11]
    assert Enum.map(last, & &1.hub_lock) == [:master_only, :none, :master_only, :master_only]
  end

  test "an urgent card stands before the others that are yours, given to you or not", ctx do
    %{card: card, admin: admin} = ctx
    urgent = Map.put(card.decision, "urgent", true)
    caller = Map.put(card.decision, "caller", true)

    seed!(card, [
      %{title: "Called", decision: caller, inserted_at: ago(card, 300)},
      %{title: "Given", given_to_id: admin.id, inserted_at: ago(card, 300)},
      %{title: "Urgent later", decision: urgent, urgent: true, until: ago(card, -1)},
      %{title: "Urgent", decision: urgent, urgent: true, until: nil, inserted_at: ago(card, 9)},
      %{title: "Urgent, given", urgent: true, given_to_id: admin.id, inserted_at: ago(card, 1)},
      %{
        title: "Urgent, only read",
        urgent: true,
        decision: Map.put(urgent, "not_by", admin.id),
        inserted_at: ago(card, 300)
      }
    ])

    order = ["Urgent", "Urgent, given", "Urgent later", "Given", "Called"]
    cards = MishkaAutomation.deck_waiting!(ctx.opts)
    assert cards |> titles() |> Enum.take(5) == order
    assert cards |> List.last() |> Map.get(:title) == "Urgent, only read"

    # What is before a card and next after it follows the same order.
    for at <- 0..5 do
      deck = Index.deck(admin, card.site_id, "waiting", Enum.at(cards, at).id, 0)
      assert Enum.map(deck.cards, & &1.id) == cards |> Enum.take(50) |> Enum.map(& &1.id)
      assert deck.chosen.id == Enum.at(cards, at).id
    end
  end

  describe "for somebody who sees every card of the site" do
    setup ctx do
      master =
        create_admin("master-#{System.unique_integer([:positive])}@example.com", nil, ["*"])

      other = create_admin("other@example.com", ctx.site.id, ["admin:dashboard:automation:*"])
      Map.merge(ctx, %{master: master, other: other})
    end

    # A card of `person` alone, as a step that names them asks it.
    defp of(person, title, more),
      do: Map.merge(%{title: title, asked: ["user:" <> person.id], until: nil}, more)

    test "their own cards stand before somebody else's urgent one, with Urgent too", ctx do
      %{card: card, site: site, other: other} = ctx
      caller = Map.put(card.decision, "caller", true)

      for {person, conn} <- [
            {ctx.master, log_in(build_conn_for_host(), ctx.master)},
            {ctx.admin, ctx.conn}
          ] do
        named = "for #{person.id}"

        seed!(card, [
          of(other, "Theirs, urgent " <> named, %{urgent: true, inserted_at: ago(card, 900)}),
          of(person, "Given away, urgent " <> named, %{
            urgent: true,
            given_to_id: other.id,
            inserted_at: ago(card, 800)
          }),
          of(other, "Theirs, waited for " <> named, %{
            decision: caller,
            inserted_at: ago(card, 700)
          }),
          of(person, "Mine, urgent " <> named, %{urgent: true, inserted_at: ago(card, 5)}),
          of(person, "Mine " <> named, %{inserted_at: ago(card, 4)}),
          of(person, "Mine, given " <> named, %{
            given_to_id: person.id,
            inserted_at: ago(card, 3)
          })
        ])

        cards = MishkaAutomation.deck_waiting!(actor: person, tenant: site.id)
        here = cards |> titles() |> Enum.filter(&String.ends_with?(&1, named))

        assert here ==
                 Enum.map(
                   [
                     "Mine, urgent ",
                     "Mine, given ",
                     "Mine ",
                     "Theirs, urgent ",
                     "Given away, urgent ",
                     "Theirs, waited for "
                   ],
                   &(&1 <> named)
                 )

        assert hd(titles(cards)) == "Mine, urgent " <> named

        {:ok, view, _html} = live(conn, @path <> "?urgent=1")
        render_async(view)
        first = Enum.find(cards, &(&1.title == "Mine, urgent " <> named))
        assert hd(shown(view)) == first.id
        assert open_card(view) == first.id

        # What stands before and after a card follows the same order.
        ids = Enum.map(cards, & &1.id)
        at = Enum.find_index(cards, &(&1.title == "Theirs, urgent " <> named))
        deck = Index.deck(person, site.id, "waiting", Enum.at(ids, at), 0)
        assert deck.beyond == %{before: at, next: Enum.at(ids, at + 1)}
      end
    end
  end

  test "Urgent narrows the deck, for a site's admin and a master, and marks each card", ctx do
    %{card: card} = ctx
    seed!(card, [%{title: "Urgent", urgent: true, inserted_at: ago(card, 500)}])

    master =
      create_admin("master-#{System.unique_integer([:positive])}@example.com", nil, ["*"])

    for conn <- [ctx.conn, log_in(build_conn_for_host(), master)] do
      {:ok, view, _html} = live(conn, @path)
      render_async(view)
      assert length(shown(view)) == 50

      view |> element("[data-testid=deck-urgent]") |> render_click()
      assert assert_patch(view) =~ "urgent=1"
      render_async(view)
      assert [id] = shown(view)
      assert open_card(view) == id
      assert has_element?(view, "[data-card='#{id}'] [data-testid=card-urgent]", "Urgent")
      assert has_element?(view, "[data-testid=chosen-urgent]", "Urgent")

      view |> element("[data-testid=deck-urgent]") |> render_click()
      refute assert_patch(view) =~ "urgent"
      render_async(view)
      assert length(shown(view)) == 50
    end

    # No answered card is urgent, and the page says so.
    {:ok, view, _html} = live(ctx.conn, @path <> "?tab=answered&urgent=1")
    render_async(view)
    assert has_element?(view, "h2, p, div", "No urgent card here")
  end

  test "a card is urgent by its step's setting, never by what the run holds", ctx do
    says = %{"urgent" => true, "decision" => %{"urgent" => true}, "words" => ~s({"urgent": true})}

    card! = fn name, more ->
      settings =
        Map.merge(
          %{
            "prompt" => "{{input.words}}",
            "body" => "{{input}}",
            "answered_by" => ["user:" <> ctx.admin.id]
          },
          more
        )

      draft = %{
        "meta" => %{"name" => name},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "ask", "name" => "Ask"}],
        "steps" => [step("ask", "approval", name, settings)]
      }

      workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
      start_run!(%{workflow_id: workflow.id, input: says}, ctx.opts)
      drain()
      ctx.opts |> MishkaAutomation.deck_waiting!() |> Enum.find(&(&1.title == name))
    end

    assert %{urgent: true, decision: %{"urgent" => true}} = card!.("Set", %{"urgent" => true})
    plain = card!.("Not set", %{})
    refute plain.urgent or plain.decision["urgent"]
  end

  test "before and next of an open card follow the same order over pages of cards", ctx do
    %{card: card, admin: admin} = ctx
    caller = Map.put(card.decision, "caller", true)
    soon = ago(card, -9)

    # Sixty that end, the newest soonest, two of them at one moment; eight given and eight waited for.
    seed!(
      card,
      [
        %{title: "Same moment, older", until: soon, inserted_at: ago(card, 40)},
        %{title: "Same moment", until: soon, inserted_at: ago(card, 30)}
      ] ++
        for(n <- 1..58, do: %{until: ago(card, n - 200), inserted_at: ago(card, 100 - n)}) ++
        for(
          n <- 1..8,
          do: %{given_to_id: admin.id, until: ago(card, n - 90), inserted_at: ago(card, 90 - n)}
        ) ++
        for(
          n <- 1..8,
          do: %{decision: caller, until: ago(card, n - 90), inserted_at: ago(card, 90 - n)}
        )
    )

    cards =
      MishkaAutomation.deck_waiting!([load: [deck_group: Audience.args(admin)]] ++ ctx.opts)

    groups = Enum.map(cards, & &1.deck_group)
    assert groups == Enum.sort(groups)
    assert Enum.frequencies(groups) == %{2 => 8, 3 => 8, 4 => 61, 5 => 70}

    in_group = fn group -> Enum.filter(cards, &(&1.deck_group == group)) end

    for group <- [2, 3, 5],
        came = Enum.map(in_group.(group), & &1.inserted_at),
        do: assert(came == Enum.sort(came, DateTime))

    ends = Enum.map(in_group.(4), & &1.until)
    assert ends == Enum.sort(ends, DateTime)
    assert in_group.(4) |> titles() |> Enum.take(2) == ["Same moment, older", "Same moment"]

    # A card that the first page of fifty does not hold says how many wait before it and which is
    # next, as the whole list has it.
    ids = Enum.map(cards, & &1.id)

    for at <- [50, 60, 76, 77, 100, 146] do
      deck = Index.deck(admin, card.site_id, "waiting", Enum.at(ids, at), 0)
      assert deck.chosen.id == Enum.at(ids, at)
      assert deck.beyond == %{before: at, next: Enum.at(ids, rem(at + 1, length(ids)))}
    end

    assert Enum.map(Index.deck(admin, card.site_id, "waiting", nil, 0).cards, & &1.id) ==
             Enum.take(ids, 50)
  end

  test "the page says the order in one line above more than one waiting card", ctx do
    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)

    assert has_element?(
             view,
             "[data-testid=deck-order]",
             "Yours first, then the others. In both the urgent ones lead, then what somebody waits for, then what ends soonest, then the oldest. What you can only end or read comes last."
           )

    {:ok, view, _html} = live(ctx.conn, @path <> "?tab=answered")
    render_async(view)
    refute has_element?(view, "[data-testid=deck-order]")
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
