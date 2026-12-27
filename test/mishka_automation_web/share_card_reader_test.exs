# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ShareCardReaderTest do
  @moduledoc """
  Asking to share a note lets the people who decide read it on its card, until they have decided
  (`MishkaAutomation.Decisions.Audience.hub_lock/1`): they and nobody else, there and nowhere else,
  and a note that is one person's own only once that person asked by their own hand. Read on the
  pages, by a read, a search and an agent of the reader's.
  """

  use MishkaAutomation.Test.KnowledgePageCase
  use MishkaAutomation.Test.HubToolCase

  import MishkaAutomation.Test.Knowledge,
    only: [share_request: 1, decide_share: 3, decide_share: 4, reader: 2, index!: 1, search: 3]

  require Ash.Query

  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.Hooks.TopbarSearch
  alias MishkaAutomation.Knowledge.{KeptNotice, ShareCard}
  alias MishkaAutomation.{KnowledgeNote, KnowledgeShareRequest, Scope, Wait}
  alias MishkaAutomation.People.{Roster, Tiles}
  alias MishkaAutomation.Resources.Notifiers.CountCards
  alias MishkaAutomation.Resources.Preparations.Veiled
  alias MishkaAutomationWeb.{Control, Overview, People}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Decisions.Index
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Notify.Notification

  @moduletag :capture_log

  @writer ["admin:dashboard:automation:knowledge", "admin:dashboard:automation:knowledge:write"]
  @share "admin:dashboard:automation:knowledge:share"
  @cards "admin:dashboard:automation:decision"

  @title "Harvest rota"
  @text "Forty lanterns by the gate"
  @words [@title, "lanterns"]
  @plain "A note asks to be shared with everyone on this site"

  setup ctx do
    owner = reader(ctx.site, permissions: [@cards | @writer])
    # An agent's note for the site is kept, so it is its person's until they ask.
    memory =
      MishkaAutomation.update_knowledge_memory!(ctx.memory, %{bot_notes_wait: false},
        actor: ctx.master
      )

    %{
      memory: memory,
      owner: owner,
      # Answers the share cards; finds no note of the owner's in Knowledge.
      decider: reader(ctx.site, permissions: [@cards, @share]),
      # Holds all of Automation, so reads every card of the site and may answer them.
      chief: reader(ctx.site, permissions: ["admin:dashboard:automation:*"]),
      # Knows of the cards, and may share nothing.
      onlooker: reader(ctx.site, permissions: [@cards, "admin:dashboard:automation:workflow"]),
      stranger: reader(create_site!(), permissions: [@cards, @share])
    }
  end

  # The owner's own note, for the whole site by their own hand.
  defp asked!(ctx) do
    note = note!(ctx, title: @title, text: @text, scope: :site, actor: ctx.owner)
    request = share_request(note)
    %{note: note, request: request, card: stored(ctx, request.card_id)}
  end

  # A note an agent of the owner's wants for the whole site.
  defp wished!(ctx) do
    KnowledgeNote
    |> Ash.Changeset.for_create(
      :add,
      %{memory_id: ctx.memory.id, title: @title, text: @text, scope: :site},
      actor: ctx.owner,
      tenant: ctx.site.id,
      context: by_agent()
    )
    |> Ash.create!()
  end

  defp by_agent, do: %{shared: %{hub: %{client_id: Ash.UUID.generate()}}}

  # An open card about a note its owner has not asked to share.
  defp unasked!(ctx) do
    asked = asked!(ctx)
    %{asked | request: Ash.Seed.update!(asked.request, %{owner_asked: false})}
  end

  defp stored(ctx, id), do: Ash.get!(Wait, id, authorize?: false, tenant: ctx.site.id)
  defp reload(note), do: Ash.get!(KnowledgeNote, note.id, tenant: note.site_id, authorize?: false)

  defp deck(actor, action),
    do:
      Wait
      |> Ash.Query.for_read(action, %{}, actor: actor, tenant: actor.site_id)
      |> Ash.read!()

  defp overview(person) do
    {:ok, waiting} = Overview.Page.waiting(person)
    waiting
  end

  # The cards under "Assigned to me".
  defp mine(actor) do
    Wait
    |> Ash.Query.for_read(:deck_waiting, %{only_mine: true}, actor: actor, tenant: actor.site_id)
    |> Ash.read!()
  end

  # A read of the card `id` that has `person` for its reader, whatever lets them see the row.
  defp card_for(person, id) do
    Wait
    |> Veiled.for_reader(person)
    |> Ash.Query.for_read(:cards, %{})
    |> Ash.Query.filter(id == ^id)
    |> Ash.read_one!(authorize?: false, tenant: person.site_id || :none)
  end

  defp on_card(card, person), do: ShareCard.with_note(card, person)
  defp said(value), do: value |> inspect(limit: :infinity, printable_limit: :infinity)

  defp assert_unsaid(value) do
    said = said(value)
    for word <- @words, do: refute(said =~ word, "#{word} is said: #{said}")
    value
  end

  defp open(user, address) do
    {:ok, view, _html} = live(log_in(build_conn_for_host(), user), address)
    render_async(view)
    view
  end

  defp html(view), do: view |> render() |> unmarked()

  # The page without the bell of the top bar, which told whoever decides which note waits.
  defp assert_page_unsaid(view) do
    page = view |> element("[data-testid=decisions-page]") |> render() |> unmarked()

    for word <- @words, [before, rest] <- [String.split(page, word, parts: 2)] do
      flunk(
        "the page says #{word}: ...#{String.slice(before, -300, 300)}[#{word}]#{String.slice(rest, 0, 80)}"
      )
    end

    view
  end

  defp approve(card, actor),
    do: Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, actor)

  defp told(ctx, person, type),
    do:
      Notification
      |> Ash.Query.filter(user_id == ^person.id and type == ^type)
      |> Ash.read!(authorize?: false, tenant: ctx.site.id)

  describe "while the card waits" do
    test "whoever decides reads the title and the text on it, and may approve it", ctx do
      %{card: %{id: id}, note: note} = asked!(ctx)

      for person <- [ctx.decider, ctx.master] do
        assert {:error, _not_theirs} = Ash.get(KnowledgeNote, note.id, scope_of(ctx, person))
        assert [%{id: ^id, hub_lock: :none} = card] = deck(person, :deck_waiting)
        assert card.title =~ @title
        assert %{"on_card" => true} = look = on_card(card, person).decision["look"]
        assert said(look) =~ @text
        refute said(look) =~ Routes.knowledge_note_path(note.id)
      end

      view = open(ctx.decider, Index.address(%{"tab" => "waiting"}))
      assert html(view) =~ @text
      view |> element("[data-testid=chosen-approve]") |> render_click()
      assert %{scope: :site, owner_id: nil} = reload(note)
    end

    test "the note's text is nowhere else theirs", ctx do
      %{note: note} = asked!(ctx)
      index!(ctx.site)

      for person <- [ctx.decider, ctx.master, ctx.onlooker] do
        found = search(person, "forty lanterns gate", site_id: ctx.site.id)
        refute Enum.any?(found.hits, &(&1.note_id == note.id))
      end
    end

    test "a reader of the cards who may not answer reads that a note asks, and no word of it",
         ctx do
      %{card: %{id: id}, note: note} = asked!(ctx)

      assert deck(ctx.onlooker, :deck_waiting) == []
      assert %{hub_lock: :not_yours} = card = card_for(ctx.onlooker, id)
      assert unmarked(card.title) == @plain
      assert_unsaid(card)
      refute said(card) =~ note.id
      assert card |> on_card(ctx.onlooker) |> assert_unsaid() == card
      assert {:error, _refused} = approve(card, ctx.onlooker)

      view = open(ctx.onlooker, Index.address(%{"tab" => "waiting", "card" => id}))
      assert_page_unsaid(view)

      for button <- ~w(approve reject close),
          do: refute(has_element?(view, "[data-testid=chosen-#{button}]"))

      assert reload(note).scope == :personal
    end

    test "a second site reads nothing of it", ctx do
      %{card: card, request: request} = asked!(ctx)
      assert deck(ctx.stranger, :deck_waiting) == []
      assert {:error, _refused} = approve(card, ctx.stranger)

      opts = [actor: ctx.stranger, tenant: ctx.stranger.site_id]
      assert {:error, _gone} = Ash.get(KnowledgeShareRequest, request.id, opts)
    end

    test "its owner is told on the note's page who reads it", ctx do
      %{note: note} = asked!(ctx)
      conn = log_in(build_conn_for_host(), ctx.owner)
      {:ok, view, _html} = open_knowledge(conn, :note, note, tab: "sharing")
      render_async(view)

      line = view |> element("[data-kind=share_open]") |> render() |> unmarked()
      assert line =~ "Asks to be shared with"
      assert line =~ "Whoever may share notes can read it on its card until it is decided."
      assert has_element?(view, "[data-testid=knowledge-note-take-back]", "Take it back")
    end
  end

  describe "a card whose note is gone" do
    setup ctx do
      asked = asked!(ctx)
      Ash.Seed.update!(asked.note, %{archived_at: DateTime.utc_now(), state: :archived})
      asked
    end

    test "cannot be approved, only closed", ctx do
      assert [%{hub_lock: :gone} = card] = deck(ctx.decider, :deck_waiting)
      assert_unsaid(card)
      assert {:error, error} = approve(card, ctx.decider)
      assert Exception.message(error) =~ "can only be closed"

      view = open(ctx.decider, Index.address(%{"tab" => "waiting"}))
      refute has_element?(view, "[data-testid=chosen-approve]")
      view |> element("[data-testid=chosen-close]") |> render_click()

      assert %{state: :answered} = stored(ctx, card.id)
      assert share_request(ctx.note) == nil

      assert %{state: :archived, scope: :personal} =
               Ash.get!(KnowledgeNote, ctx.note.id,
                 action: :engine_read,
                 tenant: ctx.site.id,
                 authorize?: false
               )
    end

    test "is no business of whoever may not answer it", ctx do
      assert %{hub_lock: :not_yours} = card = card_for(ctx.onlooker, ctx.card.id)
      close = %{answer: %{"answer" => "rejected"}}
      assert {:error, _refused} = Scope.update(card, :answer, close, ctx.onlooker)
    end
  end

  describe "once it was decided" do
    test "a note kept narrow is its owner's alone again", ctx do
      %{card: %{id: id}, request: request} = asked!(ctx)
      {:ok, _kept} = decide_share(request, "rejected", ctx.decider, note: "Not yet.")

      for person <- [ctx.decider, ctx.master, ctx.chief] do
        assert [%{id: ^id} = card] = deck(person, :deck_answered)
        assert_unsaid(card)
        assert_unsaid(on_card(card, person))
        assert unmarked(card.title) == @plain

        view = open(person, Index.address(%{"tab" => "answered", "card" => id}))
        assert_page_unsaid(view)
      end

      assert_unsaid(card_for(ctx.onlooker, id))
      assert card_for(ctx.owner, id).title =~ @title
    end

    test "a request that was taken back is read by nobody else", ctx do
      %{card: %{id: id}, request: request} = asked!(ctx)
      {:ok, _back} = Scope.update(request, :take_back, %{}, ctx.owner)

      for person <- [ctx.decider, ctx.chief, ctx.onlooker] do
        assert deck(person, :deck_waiting) == []
        assert_unsaid(card_for(person, id))
      end
    end

    test "an approved note is read where it was shared", ctx do
      %{card: %{id: id}, request: request} = asked!(ctx)
      {:ok, _approved} = decide_share(request, "approved", ctx.decider)

      for person <- [ctx.decider, ctx.chief, ctx.onlooker],
          do: assert(card_for(person, id).title =~ @title)
    end

    test "Undo opens the card to the same people", ctx do
      %{card: %{id: id}, request: request} = asked!(ctx)
      {:ok, kept} = decide_share(request, "rejected", ctx.decider, note: "Not yet.")
      {:ok, _open} = Scope.update(kept, :undo, %{}, ctx.decider)
      assert [%{id: ^id, hub_lock: :none} = card] = deck(ctx.decider, :deck_waiting)
      assert said(on_card(card, ctx.decider)) =~ @text
      assert %{hub_lock: :not_yours} = card_for(ctx.onlooker, id)
    end
  end

  describe "a person's own note that an agent wants for the whole site" do
    test "asks nobody: it stays its owner's, who is told once how to ask", ctx do
      note = wished!(ctx)
      assert %{scope: :personal, owner_id: owner_id} = note
      assert owner_id == ctx.owner.id
      assert share_request(note) == nil
      assert deck(ctx.master, :deck_waiting) == []

      assert [%{title: title, body: body, link: link}] = told(ctx, ctx.owner, KeptNotice.notice())
      assert title == "Your note was kept to yourself"
      assert unmarked(body) =~ @title
      assert link == Routes.knowledge_note_path(note.id, "sharing")

      {:ok, _edited} =
        Scope.update(note, :edit, %{text: @text <> "."}, ctx.owner, context: by_agent())

      assert [_once] = told(ctx, ctx.owner, KeptNotice.notice())
    end

    test "opens its card by the owner's own hand, and by no agent of theirs", ctx do
      note = wished!(ctx)
      ask = %{note_id: note.id, to_scope: :site, why: "All need it."}
      opts = [actor: ctx.owner, tenant: ctx.site.id]

      assert {:error, error} =
               KnowledgeShareRequest
               |> Ash.Changeset.for_create(:ask, ask, [context: by_agent()] ++ opts)
               |> Ash.create()

      assert Exception.message(error) =~ "by hand on its page"

      conn = log_in(build_conn_for_host(), ctx.owner)
      {:ok, view, _html} = open_knowledge(conn, :note, note, tab: "sharing")
      view |> element("[data-testid=knowledge-note-head-share]") |> render_click()

      assert has_element?(
               view,
               "#knowledge-share-ask-window",
               "The people who decide will read this note."
             )

      view
      |> form("#knowledge-share-ask-window form")
      |> render_submit(%{"form" => %{"to_scope" => "site", "why" => "All need it."}})

      assert [%{hub_lock: :none} = card] = deck(ctx.decider, :deck_waiting)
      assert said(on_card(card, ctx.decider)) =~ @text
      assert %{hub_lock: :not_yours} = card_for(ctx.onlooker, card.id)
    end

    test "stands in no deck but its owner's while they have not asked, and says so at its address",
         ctx do
      %{card: %{id: id}, note: note, request: request} = unasked!(ctx)
      %{card: %{id: other}} = asked!(ctx)

      for person <- [ctx.decider, ctx.chief, ctx.master] do
        assert [%{id: ^other}] = deck(person, :deck_waiting)
        assert [%{id: ^other}] = mine(person)

        assert %{chosen: %{id: ^id, hub_lock: :owner_first} = card, counts: %{waiting: 1}} =
                 Index.deck(person, ctx.site.id, "waiting", id, 0)

        assert_unsaid(card)
        assert_unsaid(on_card(card, person))
        assert card.title == "A note its owner has not asked to share"
        assert Card.veiled_text(card)
        assert {:error, error} = approve(card, person)
        assert Exception.message(error) =~ "Its owner has not asked to share it"

        view = open(person, Index.address(%{"tab" => "waiting", "card" => id}))
        assert has_element?(view, "[data-testid=chosen-locked]", "Its owner has not asked")
        refute has_element?(view, "[data-testid=chosen-approve]")
      end

      assert CountCards.count(ctx.site.id) == 1
      assert CountCards.count_all()[ctx.site.id] == 1
      assert %{waiting: 1, cards: [%{id: shown}]} = Tiles.compute(ctx.site.id)
      refute shown == id
      refute ShareCard.answerable?(stored(ctx, id))

      ask = %{note_id: note.id, to_scope: :site, why: "All need it."}
      opts = [actor: ctx.owner, tenant: ctx.site.id]
      now = KnowledgeShareRequest |> Ash.Changeset.for_create(:ask, ask, opts) |> Ash.create!()

      refute now.card_id == id
      refute stored(ctx, id).state == :open
      assert %{state: :taken_back} = Ash.reload!(request, authorize?: false, tenant: ctx.site.id)
      waiting = deck(ctx.decider, :deck_waiting)
      assert %{hub_lock: :none, title: title} = Enum.find(waiting, &(&1.id == now.card_id))
      assert title =~ @title
    end

    test "is in no number of waiting cards, its owner's own included, wherever one is shown",
         ctx do
      %{card: %{id: id}, note: note} = unasked!(ctx)
      Ash.Seed.update!(note, %{owner_id: ctx.chief.id})
      %{card: %{id: asked}} = asked!(ctx)

      for person <- [ctx.chief, ctx.master] do
        assert %{count: 1, cards: [%{id: ^asked}]} = overview(person)
        assert %{waiting: 1, deck: %{waiting: 1, outside: 1}} = Control.Page.cards(person)
      end

      assert CountCards.count(ctx.site.id) == 1
      assert CountCards.count_all()[ctx.site.id] == 1

      for site_id <- [ctx.site.id, nil],
          do: assert(%{waiting: 1, cards: [%{id: ^asked}]} = Tiles.compute(site_id))

      assert Roster.one(ctx.site.id, ctx.chief.id).waiting == 1
      assert %{person: person, waiting: 1} = People.Page.person(ctx.master, ctx.chief.id)

      assert %{cards: [%{id: ^asked}], more?: false} =
               People.Page.waiting(person, ctx.site.id, 0, ctx.master)

      # Their own deck still holds it, to ask by hand or to take back.
      assert ctx.chief |> deck(:deck_waiting) |> Enum.map(& &1.id) |> Enum.sort() ==
               Enum.sort([id, asked])
    end

    test "is in the deck of an owner who reads the cards, and in nobody else's", ctx do
      %{card: %{id: id}, note: note} = unasked!(ctx)
      Ash.Seed.update!(note, %{owner_id: ctx.chief.id})
      assert [%{id: ^id, hub_lock: :none}] = deck(ctx.chief, :deck_waiting)
      assert deck(ctx.decider, :deck_waiting) == []
    end
  end

  describe "a request that comes back on its look-again date" do
    test "opens a shared note to who decides, and one that is a person's own again to nobody",
         ctx do
      for {place, lock} <- [
            {%{}, :none},
            {%{scope: :personal, owner_id: ctx.owner.id}, :owner_first}
          ] do
        %{note: note, request: request} = asked!(ctx)
        {:ok, approved} = decide_share(request, "approved", ctx.decider)
        note |> reload() |> Ash.Seed.update!(place)

        again =
          approved
          |> Ash.Changeset.for_update(:look_again, %{}, authorize?: false, tenant: ctx.site.id)
          |> Ash.update!()

        assert %{hub_lock: ^lock} = card_for(ctx.decider, again.card_id)
      end
    end
  end

  describe "what a search, a list and an agent tell" do
    test "a filter or a sort by a card's words finds only the cards read whole", ctx do
      find = fn ->
        for query <- [
              Ash.Query.filter(Wait, contains(title, @title)),
              Ash.Query.sort(Wait, :title)
            ] do
          length(Ash.read!(query, actor: ctx.chief, tenant: ctx.site.id))
        end
      end

      top_bar = fn ->
        @title
        |> TopbarSearch.groups(AccessPermissions.with_permissions(ctx.chief))
        |> Enum.find(%{rows: []}, &(&1.id == "automation-cards"))
        |> Map.fetch!(:rows)
        |> length()
      end

      %{request: request} = unasked!(ctx)
      assert {find.(), top_bar.()} == {[0, 0], 0}

      Ash.Seed.update!(request, %{owner_asked: true})
      assert {find.(), top_bar.()} == {[1, 1], 1}
    end

    test "a request says its note's title to who reads the card, then to the owner alone", ctx do
      %{request: request} = asked!(ctx)
      titled = Ash.Query.filter(KnowledgeShareRequest, contains(note_title, @title))

      find = fn person ->
        opts = [actor: person, tenant: ctx.site.id]

        read =
          Ash.get!(KnowledgeShareRequest, request.id, [load: [:note_title, :decidable]] ++ opts)

        {read.note_title, read.decidable, length(Ash.read!(titled, opts))}
      end

      assert find.(ctx.decider) == {@title, true, 1}
      assert find.(ctx.owner) == {@title, false, 1}

      {:ok, _kept} = decide_share(request, "rejected", ctx.decider, note: "Not yet.")
      assert find.(ctx.decider) == {nil, false, 0}
      assert find.(ctx.owner) == {@title, false, 1}
    end

    test "an agent reads the cards as its person may", ctx do
      %{request: request} = unasked!(ctx)
      ask = &(&1 |> caller(ctx.site.id) |> call_tool("automation:wait:cards", &2))
      filter = %{"filter" => [%{"field" => "title", "operator" => "contains", "value" => @title}]}
      found = fn person -> person |> ask.(filter) |> assert_allowed() |> record_ids() end

      for args <- [%{}, %{"fields" => ["title"]}, %{"fields" => ["decision", "until"]}],
          do: ctx.chief |> ask.(args) |> assert_allowed() |> assert_unsaid()

      assert found.(ctx.chief) == []
      assert found.(ctx.onlooker) == []

      Ash.Seed.update!(request, %{owner_asked: true})
      assert [_id] = found.(ctx.chief)
      assert found.(ctx.onlooker) == []

      {:ok, _kept} = decide_share(request, "rejected", ctx.chief, note: "Not yet.")
      assert found.(ctx.chief) == []
      ctx.chief |> ask.(%{}) |> assert_allowed() |> assert_unsaid()
    end

    test "the bell of whoever decides names the note", ctx do
      %{card: card} = asked!(ctx)
      drain()
      assert [%{body: body}] = told(ctx, ctx.decider, "automation:card:new")
      assert body =~ @title
      assert told(ctx, ctx.onlooker, "automation:card:new") == []
      assert_unsaid(ShareCard.title_for_anyone(card))
    end
  end

  defp scope_of(ctx, person), do: [actor: person, tenant: ctx.site.id]
end
