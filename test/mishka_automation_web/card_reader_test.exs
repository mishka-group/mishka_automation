# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.CardReaderTest do
  @moduledoc """
  A card says to each reader what they may open
  (`MishkaAutomation.Resources.Preparations.Veiled`): an agent's change of a post is read whole by
  the person it acts as and by whoever holds their rights, and by nobody else, open or ended, on
  the pages, by a read, by the hub's own tools, in the bell and by email. A workflow's card is its
  run's, for every one its project lets read that run.
  """
  # The CMS is marked installed and the stand-in blog is an application, both the node's.
  use MishkaAutomation.ConnCase, async: false
  use MishkaAutomation.Test.HubToolCase

  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.Decisions.{Card, CardForm, NamedRecords, Notices, Settings}
  alias MishkaAutomation.Hooks.{BuilderAgentCards, TopbarSearch}
  alias MishkaAutomation.Hub.{AskedCard, Call}
  alias MishkaAutomation.{HubCall, Scope, ToolChange, Wait}
  alias MishkaAutomation.People.Tiles
  alias MishkaAutomation.Resources.Preparations.Veiled
  alias MishkaAutomation.Test.BlogDesk
  alias MishkaAutomationWeb.Decisions.Press
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Decisions.Index
  alias MishkaAutomationWeb.Overview
  alias MishkaAutomationWeb.People.Page
  alias MishkaAutomationWeb.Run.Page, as: RunPage
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Notify.Notification

  @moduletag :capture_log

  @path "/admin/dashboard/automation/decisions"
  @update "blog:blog_post:update"
  @automation "admin:dashboard:automation:*"
  @blog "admin:dashboard:blog:post"

  # What the post says and what the agent wants it to say: words nobody else may read.
  @old "Harvest supper"
  @new "Midnight feast"
  @text "Forty lanterns"
  @note "Keep the lanterns out"
  @words [@old, @new, @text, "lanterns"]

  @unseen "This card is about a record you may not open, so its words are not shown."
  @rights "Only someone with at least the rights of the person it acts as can answer this one."

  setup :serve_localhost!
  setup {Swoosh.TestAssertions, :set_swoosh_global}

  setup %{site: site} do
    :ok = BlogDesk.install!()
    ctx = people!([@automation], apps: [:mishka_blog])
    other = ctx.other

    for %{id: id} <- [site, other],
        app <- [:mishka_automation, :mishka_blog],
        do: :ok = MishkaCmsCore.Install.Extensions.mark_installed!(id, app, "0.0.1")

    post = BlogDesk.post!(site.id, %{title: @old, content: "<p>Its old words.</p>"})

    %{
      site: site,
      other: other,
      post: post,
      writer: person!(site, [@blog]),
      colleague: person!(site, [@automation]),
      editor: person!(site, [@automation, @blog]),
      decider: person!(site, ["admin:dashboard:automation:decision"]),
      master: ctx.master,
      stranger: ctx.stranger
    }
  end

  defp person!(site, permissions),
    do: create_user_with_permissions!(permissions, site_id: site.id)

  defp input, do: %{"title" => @new, "content" => "<p>#{@text} and a drum.</p>"}

  # The card of the writer's agent, which wants to change the published post.
  defp asked!(ctx, input \\ input()), do: asked_as!(ctx, ctx.writer, input)

  defp asked_as!(ctx, person, input) do
    hub = caller(person, ctx.site.id, group: "dev", read_only: false)

    assert {:asked, %{card: id, call: call}} =
             call_tool(hub, @update, %{"id" => ctx.post.id, "input" => input})

    %{card: stored(ctx.site, id), hub: hub, call: call}
  end

  defp stored(site, id), do: Ash.get!(Wait, id, authorize?: false, tenant: site.id)

  defp answer!(card, actor, answer),
    do: {:ok, _answered} = Scope.update(card, :answer, %{answer: answer}, actor)

  defp refuse!(card, actor),
    do: answer!(card, actor, %{"answer" => "rejected", "note" => @note, "reason_kind" => "wrong"})

  defp expire!(card) do
    card
    |> Ash.Changeset.for_update(:expire, %{}, authorize?: false, tenant: card.site_id)
    |> Ash.update!()
  end

  defp deck(actor, action),
    do:
      Wait
      |> Ash.Query.for_read(action, %{}, actor: actor, tenant: actor.site_id)
      |> Ash.read!()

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

  # The people whose reading of a card this file compares: who reads it whole and who does not.
  defp whole(ctx), do: [ctx.editor, ctx.master]
  defp plainly(ctx), do: [ctx.colleague, ctx.decider]

  describe "a read of an agent's card" do
    test "says the whole card to who may open the post, and to nobody else", ctx do
      %{card: %{id: id} = card} = asked!(ctx)
      assert card.title =~ @old
      assert card.decision["body"] =~ @new

      for reader <- whole(ctx) do
        assert [%{id: ^id, hub_lock: :none} = read] = deck(reader, :deck_waiting)
        assert {read.title, read.decision} == {card.title, card.decision}
      end

      for reader <- plainly(ctx) do
        assert [%{id: ^id, hub_lock: :rights} = read] = deck(reader, :deck_waiting)
        assert_unsaid(read)
        refute said(read) =~ ctx.post.id

        assert read.title == "An agent wants to change a record"
        assert read.decision["veiled"]
        assert read.decision["acts_as"] == ctx.writer.id
        assert read.decision["tool"] == @update
        assert Card.veiled_text(read) == @unseen
        assert NamedRecords.of(read, reader) == %{}
      end
    end

    test "says no words of it once it was answered, took its time or was taken back", ctx do
      %{card: answered} = asked!(ctx)
      refuse!(answered, ctx.editor)

      %{card: expired} = asked!(ctx, %{"title" => @new})
      expire!(expired)

      %{hub: hub, call: call} = asked!(ctx, %{"content" => @text})
      assert {:ok, _line} = AskedCard.add_line(hub, call, "For the #{@old}.")
      assert {:ok, _back} = AskedCard.take_back(hub, call, "The #{@old} is off.")

      for reader <- plainly(ctx) do
        assert [%{answer: %{"answer" => "rejected"}} = read] = deck(reader, :deck_answered)
        assert_unsaid(read)
        assert read.answered_by_id == ctx.editor.id
        assert read.then_text == "The agent's call is refused"

        assert [_one, _two] = ended = deck(reader, :deck_expired)
        assert_unsaid(ended)

        for %{state: :taken_back} = card <- ended,
            do: refute(Card.taken_back_text(card) =~ "\"")
      end

      for reader <- whole(ctx) do
        assert [%{answer: %{"note" => @note}}] = deck(reader, :deck_answered)
        assert reader |> deck(:deck_expired) |> said() =~ "The #{@old} is off."
      end
    end

    test "every read of a card with a reader says the same, whatever it selects", ctx do
      %{card: %{id: id}} = asked!(ctx)
      actor = ctx.colleague
      opts = [actor: actor, tenant: ctx.site.id]

      for action <- [:read, :cards, :deck_waiting] do
        query = Wait |> Ash.Query.for_read(action, %{}, opts) |> Ash.Query.filter(id == ^id)
        assert [read] = Ash.read!(query)
        assert_unsaid(read)
      end

      for select <- [[:id, :title], [:title, :decision], [:id, :decision]] do
        assert [read] = Wait |> Ash.Query.select(select) |> Ash.read!(opts)
        assert_unsaid(read)
      end

      assert [read] = Wait |> Ash.Query.select([:id, :until]) |> Ash.read!(opts)
      assert %Ash.NotLoaded{} = read.title
      assert Ash.load!(read, [:workflow_archived], opts).id == id
    end

    test "the engine reads the card as it was asked, whoever it works for", ctx do
      %{card: card} = asked!(ctx)
      opts = [actor: ctx.colleague, tenant: ctx.site.id, authorize?: false]
      assert [read] = Ash.read!(Wait, [action: :engine_read] ++ opts)
      assert read.title == card.title
      assert stored(ctx.site, card.id).decision == card.decision
    end

    test "the card's own person reads it whole in the editor and by its id", ctx do
      %{card: card} = asked!(ctx)

      assert [read] = BuilderAgentCards.cards(nil, ctx.post.id, ctx.site.id, ctx.writer)
      assert read.title == card.title
      assert read.body =~ @new

      assert [read] = BuilderAgentCards.cards(nil, ctx.post.id, ctx.site.id, ctx.colleague)
      assert_unsaid(read)
      assert read.body == @unseen
      assert read.locked == @rights
    end

    test "a person of another site reads nothing", ctx do
      %{card: card} = asked!(ctx)
      assert deck(ctx.stranger, :deck_waiting) == []

      assert Wait
             |> Ash.Query.filter(id == ^card.id)
             |> Ash.read!(actor: ctx.stranger, tenant: ctx.other.id) == []

      assert {:error, _gone} = CardForm.card(card.id, ctx.stranger)
    end

    test "who may only know of it cannot answer it, and it stays as it was asked", ctx do
      %{card: card} = asked!(ctx)
      [read] = deck(ctx.colleague, :deck_waiting)

      for {action, args} <- [
            answer: %{answer: %{"answer" => "approved"}},
            give: %{to_id: ctx.editor.id}
          ] do
        assert {:error, error} = Scope.update(read, action, args, ctx.colleague)
        assert Exception.message(error) =~ @rights
      end

      now = stored(ctx.site, card.id)
      assert {now.state, now.title, now.decision} == {:open, card.title, card.decision}
    end
  end

  describe "what a search of the cards tells" do
    setup ctx, do: asked!(ctx)

    test "a filter or a sort by a card's words finds only the cards read whole", ctx do
      find = fn reader, query -> Ash.read!(query, actor: reader, tenant: reader.site_id) end

      for query <- [
            Ash.Query.filter(Wait, contains(title, @old)),
            Ash.Query.filter(Wait, not contains(title, "nothing like it")),
            Ash.Query.sort(Wait, title: :asc)
          ] do
        assert find.(ctx.colleague, query) == []
        refute Ash.exists?(query, actor: ctx.colleague, tenant: ctx.site.id)
        assert Ash.count!(query, actor: ctx.colleague, tenant: ctx.site.id) == 0
        assert [_card] = find.(ctx.editor, query)
      end

      assert [_card] = find.(ctx.colleague, Ash.Query.sort(Wait, inserted_at: :asc))
    end

    test "the top bar finds it by its tool and says no more", ctx do
      rows = fn query -> Enum.find(TopbarSearch.groups(query, user(ctx.colleague)), &cards?/1) end
      assert %{rows: [row]} = rows.(@update)
      assert_unsaid(row)
      assert %{rows: []} = rows.(@old)
    end
  end

  defp cards?(%{id: id}), do: id == "automation-cards"
  defp user(user), do: AccessPermissions.with_permissions(user)

  describe "an agent that reads the cards" do
    setup ctx, do: asked!(ctx)

    test "reads them as its person may", ctx do
      ask = fn reader, tool, args -> reader |> caller(ctx.site.id) |> call_tool(tool, args) end

      for tool <- ["automation:wait:deck_waiting", "automation:wait:cards"] do
        assert %{"records" => [record]} =
                 ctx.colleague |> ask.(tool, %{}) |> assert_allowed() |> assert_unsaid()

        assert record["id"] == ctx.card.id

        for args <- [%{"fields" => ["title"]}, %{"fields" => ["decision", "until"]}],
            do: ctx.colleague |> ask.(tool, args) |> assert_allowed() |> assert_unsaid()

        filter = [%{"field" => "title", "operator" => "contains", "value" => @old}]

        for args <- [%{"filter" => filter}, %{"filter" => filter, "result_type" => "count"}] do
          assert answer = ctx.colleague |> ask.(tool, args) |> assert_allowed()
          assert record_ids(answer) == [] and answer["result"] in [nil, 0]
        end

        assert %{"records" => [%{"title" => title}]} =
                 ctx.editor |> ask.(tool, %{"filter" => filter}) |> assert_allowed()

        assert title =~ @old
      end
    end

    test "is told no field of a card's words is one to ask the smallest of", ctx do
      for field <- Veiled.words(), kind <- ["min", "max", "count"] do
        answer =
          ctx.colleague
          |> caller(ctx.site.id)
          |> call_tool("automation:wait:cards", %{
            "result_type" => %{"aggregate" => kind, "field" => to_string(field)}
          })

        assert_denied(answer)
        assert_unsaid(answer)
      end
    end
  end

  describe "the Decisions page" do
    test "shows whoever may not open the post that a card waits, and who can answer it", ctx do
      %{card: card} = asked!(ctx)

      view = open(ctx.colleague, @path)
      html = view |> render() |> unmarked()
      for word <- @words, do: refute(html =~ word)
      assert has_element?(view, "[data-testid=card-veiled]", @unseen)
      assert has_element?(view, "[data-testid=chosen-locked]", @rights)
      refute has_element?(view, "[data-testid=chosen-approve]")
      refute has_element?(view, "[data-testid=chosen-body]")
      refute has_element?(view, "[data-testid=chosen-editor]")

      render_click(view, "look", %{"id" => card.id})
      html = view |> render() |> unmarked()
      for word <- @words, do: refute(html =~ word)

      view = open(ctx.editor, @path)
      assert view |> render() |> unmarked() =~ @new
      refute has_element?(view, "[data-testid=card-veiled]")
      assert has_element?(view, "[data-testid=chosen-approve]")
    end

    test "says of an answered card who answered it and how, and not what they wrote", ctx do
      %{card: card} = asked!(ctx)
      refuse!(card, ctx.editor)

      for address <- ["?tab=answered", "?tab=answered&card=" <> card.id] do
        view = open(ctx.colleague, @path <> address)
        html = view |> render() |> unmarked()
        for word <- @words, do: refute(html =~ word)
        assert html =~ "Rejected"
      end

      view = open(ctx.colleague, @path <> "?tab=answered")
      render_click(view, "open_card", %{"id" => card.id})
      assert has_element?(view, "[data-testid=drawer-answer] [data-testid=card-veiled]", @unseen)
      refute has_element?(view, "[data-testid=drawer-note]")

      view = open(ctx.master, @path <> "?tab=answered&card=" <> card.id)
      assert view |> render() |> unmarked() =~ @note
    end

    test "asks the database as often for whoever reads it whole as for whoever does not", ctx do
      asked!(ctx)
      %{card: answered} = asked!(ctx, %{"title" => @new})
      refuse!(answered, ctx.editor)

      read = fn reader, tab ->
        reader = user(reader)
        {_deck, tables} = queries(fn -> Index.deck(reader, ctx.site.id, tab, nil, 0) end)
        tables
      end

      for tab <- ["waiting", "answered"] do
        assert read.(ctx.colleague, tab) == read.(ctx.editor, tab)
      end
    end
  end

  test "a workflow's card shows its run, to whoever its project lets read that run", ctx do
    project = MishkaAutomation.create_project!(%{name: "Suppers"}, opts(ctx, ctx.editor))

    draft = %{
      "meta" => %{"name" => "Suppers"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "main",
          "type" => "approval",
          "name" => "Ask",
          "settings" => %{
            "prompt" => "Put #{@new} on the page?",
            "answered_by" => ["user:" <> ctx.editor.id]
          }
        }
      ]
    }

    workflow = published_workflow!(%{project_id: project.id, draft: draft}, opts(ctx, ctx.editor))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx, ctx.editor))
    drain()

    for reader <- [ctx.editor, ctx.colleague, ctx.master] do
      {{:ok, read}, tables} = queries(fn -> RunPage.read(run.id, reader) end)
      assert Enum.count(tables, &(&1 == "mishka_automation_waits")) == 1
      assert [%{purpose: :step, title: title, decision: decision}] = read.waits
      assert decision == stored(ctx.site, hd(read.waits).id).decision
      assert said({title, decision}) =~ @new
      assert Card.veiled_text(hd(read.waits)) == nil
    end
  end

  # The person holds these permissions from now on, as the Users page writes them.
  defp holds!(user, names, actor \\ nil) do
    user
    |> Ash.Changeset.for_update(
      :assign_permissions,
      %{permission_ids: Enum.map(names, &named_permission!(&1).id)},
      authorize?: false,
      actor: actor,
      tenant: user.site_id
    )
    |> Ash.update!()
  end

  defp lines(site),
    do:
      ToolChange
      |> Ash.Query.filter(kind == :cards_ended)
      |> Ash.read!(authorize?: false, tenant: site.id)

  # What Automation rang the bell for.
  defp told(site),
    do:
      Notification
      |> Ash.Query.filter(contains(type, "automation:"))
      |> Ash.read!(authorize?: false, tenant: site.id)
      |> Enum.map(& &1.id)

  describe "a card and the rights its person had when it asked" do
    test "is locked as before when its person gives some of them up", ctx do
      writer = person!(ctx.site, [@blog, "admin:dashboard:runtime:page"])
      %{card: %{id: id}} = asked_as!(ctx, writer, input())
      holds!(writer, ["admin:dashboard:runtime:page"])

      assert %{state: :open} = stored(ctx.site, id)
      assert lines(ctx.site) == []

      for reader <- plainly(ctx) do
        assert [%{id: ^id, hub_lock: :rights} = read] = deck(reader, :deck_waiting)
        assert_unsaid(read)
      end

      for reader <- [ctx.master, person!(ctx.site, ["admin:dashboard:*"])],
          do: assert([%{id: ^id, hub_lock: :none}] = deck(reader, :deck_waiting))
    end

    test "is not locked by a right its person was given later", ctx do
      %{card: %{id: id}} = asked!(ctx)
      holds!(ctx.writer, [@blog, "admin:dashboard:runtime:page"])

      assert [%{id: ^id, hub_lock: :none}] = deck(ctx.editor, :deck_waiting)
    end

    test "stays closed to the same people once it was answered, whatever becomes of its person",
         ctx do
      %{card: %{id: id} = card} = asked!(ctx)
      refuse!(card, ctx.editor)

      for names <- [[], [@blog]] do
        holds!(ctx.writer, names)

        for reader <- plainly(ctx) do
          assert [%{id: ^id} = read] = deck(reader, :deck_answered)
          assert_unsaid(read)
        end

        for reader <- whole(ctx),
            do: assert([%{answer: %{"note" => @note}}] = deck(reader, :deck_answered))
      end

      assert lines(ctx.site) == []
    end

    test "is a master's alone when it kept none and its person holds nothing", ctx do
      %{card: %{id: id} = card} = asked!(ctx)
      refuse!(card, ctx.editor)
      Ash.Seed.update!(card, %{acts_with: nil})
      assert [%{answer: %{"note" => @note}}] = deck(ctx.editor, :deck_answered)

      holds!(ctx.writer, [])

      for reader <- [ctx.editor | plainly(ctx)] do
        assert [%{id: ^id} = read] = deck(reader, :deck_answered)
        assert_unsaid(read)
      end

      assert [%{answer: %{"note" => @note}}] = deck(ctx.master, :deck_answered)
    end

    test "keeps them for its lock alone: no read, page, agent or message says them", ctx do
      topic = "automation:wait:#{ctx.site.id}:changed"
      :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)
      %{card: %{id: id} = card} = asked!(ctx)
      kept = Ash.load!(card, :acts_with, authorize?: false)
      assert kept.acts_with == [@blog]
      refute inspect(kept) =~ @blog

      assert_received %{topic: ^topic, payload: %{data: %{id: ^id} = sent}}
      refute said(Map.from_struct(sent)) =~ @blog

      for reader <- whole(ctx) ++ plainly(ctx) do
        opts = [actor: reader, tenant: reader.site_id]
        assert [%{id: ^id} = read] = deck(reader, :deck_waiting)
        assert %Ash.NotLoaded{} = read.acts_with
        refute read |> Map.from_struct() |> said() =~ @blog

        assert {:error, _private} =
                 Wait |> Ash.Query.filter_input(%{acts_with: %{has: @blog}}) |> Ash.read(opts)
      end

      hub = caller(ctx.editor, ctx.site.id)

      assert %{"records" => [record]} =
               hub |> call_tool("automation:wait:cards", %{}) |> assert_allowed()

      refute said(record) =~ "acts_with"
      refute said(record) =~ @blog

      hub |> call_tool("automation:wait:cards", %{"fields" => ["acts_with"]}) |> assert_denied()

      view = open(ctx.editor, @path <> "?card=" <> id)
      refute render(view) =~ @blog
    end
  end

  describe "a card whose person may use the hub no more" do
    test "ends by itself, with its call and one line in Activity", ctx do
      %{card: %{id: id}, hub: hub, call: call} = asked!(ctx)
      %{card: %{id: second}} = asked!(ctx, %{"title" => @new})
      %{card: %{id: another}} = asked_as!(ctx, ctx.editor, %{"title" => @new})
      drain()
      rung = told(ctx.site)

      holds!(ctx.writer, [], ctx.master)

      for id <- [id, second] do
        assert %{state: :cancelled, remind_at: nil, answered_by_id: nil} =
                 card = stored(ctx.site, id)

        assert Card.gone_text(card) ==
                 "The person this agent acted for can no longer use the hub"
      end

      assert %{state: :open} = stored(ctx.site, another)

      assert %{outcome: :refused, reason: "person_gone", pending: nil} =
               Ash.get!(HubCall, call, authorize?: false, tenant: ctx.site.id)

      assert [%{to: "2", by_id: by}] = lines(ctx.site)
      assert by == ctx.master.id

      assert [entry] =
               %{site_id: ctx.site.id, limit: 20, resource: to_string(ToolChange)}
               |> MishkaCmsCore.Activity.Query.page()

      assert unmarked(entry.message) ==
               "Waiting questions ended: 2. The person their agent acted for can no longer use the hub."

      drain()
      assert told(ctx.site) -- rung == []

      # Its agent, let in again, reads why, and the card stays ended.
      holds!(ctx.writer, [@blog])
      assert {:refused, :person_gone} = Call.status(hub, call)
      assert %{state: :cancelled} = stored(ctx.site, id)
      assert [_one] = lines(ctx.site)
    end

    test "says on the page that it can't be answered, and its words to the same readers", ctx do
      %{card: %{id: id}} = asked!(ctx)
      holds!(ctx.writer, [])

      for {reader, reads?} <- [{ctx.colleague, false}, {ctx.editor, true}, {ctx.master, true}] do
        view = open(reader, @path <> "?tab=answered&card=" <> id)
        assert has_element?(view, "[data-testid=drawer-gone]", "can no longer use the hub")
        html = view |> render() |> unmarked()
        assert html =~ @old == reads?
      end
    end

    test "ends when their account is removed, by each way there is", ctx do
      removals = [
        &Ash.destroy!(&1, action: :tenant_destroy, authorize?: false, tenant: ctx.site.id),
        &Ash.destroy!(&1, action: :destroy, authorize?: false),
        &Ash.destroy!(&1, action: :table_destroy, authorize?: false, tenant: ctx.site.id)
      ]

      for remove! <- removals do
        writer = person!(ctx.site, [@blog])
        %{card: %{id: id}} = asked_as!(ctx, writer, %{"title" => @new})
        remove!.(writer)
        assert %{state: :cancelled} = stored(ctx.site, id)
        assert [%{hub_lock: :none}] = expired(ctx.master, id)
      end
    end

    test "leaves another site's cards as they are, and an answer given before", ctx do
      there = person!(ctx.other, [@blog])
      post = BlogDesk.post!(ctx.other.id, %{title: @old, content: "<p>Its old words.</p>"})
      hub = caller(there, ctx.other.id, group: "dev", read_only: false)

      assert {:asked, %{card: other}} =
               call_tool(hub, @update, %{"id" => post.id, "input" => input()})

      %{card: %{id: id} = card} = asked!(ctx)
      answer!(card, ctx.editor, %{"answer" => "approved"})
      holds!(ctx.writer, [])

      assert %{state: :answered} = stored(ctx.site, id)
      assert %{state: :open} = stored(ctx.other, other)
      assert lines(ctx.other) == []
    end

    test "costs a person with no card one read more when their account is written", ctx do
      {:ok, tables} = queries(fn -> AskedCard.person_gone(ctx.colleague.id) end)
      assert tables == ["mishka_automation_waits"]
    end

    defp expired(reader, id),
      do: reader |> deck(:deck_expired) |> Enum.filter(&(&1.id == id))
  end

  describe "a press on the page" do
    # Who reads the card whole: the person it acts as, one who holds their rights, a master.
    defp answerers(ctx), do: [ctx.editor, person!(ctx.site, [@automation, @blog]), ctx.master]

    test "approves the card as it was read, by its person and by whoever may open the post",
         ctx do
      for {reader, at} <- Enum.with_index(answerers(ctx)) do
        %{card: card, hub: hub, call: call} =
          asked_as!(ctx, ctx.editor, %{"title" => "#{@new} #{at}"})

        view = open(reader, @path <> "?card=" <> card.id)
        assert has_element?(view, "[data-testid=chosen-subject], [data-testid=chosen-body]")
        view |> element("[data-testid=chosen-approve]") |> render_click()
        render_async(view)

        assert %{state: :answered, answer: %{"answer" => "approved"}} =
                 answered = stored(ctx.site, card.id)

        assert answered.answered_by_id == reader.id
        assert {:ok, %{"title" => title}} = Call.status(hub, call)
        assert title == "#{@new} #{at}"
      end
    end

    test "rejects it with the reason written", ctx do
      for reader <- answerers(ctx) do
        %{card: card} = asked_as!(ctx, ctx.editor, %{"title" => @new})
        view = open(reader, @path <> "?card=" <> card.id)
        view |> element("[data-testid=chosen-reject]") |> render_click()

        view
        |> form("[id^=reject-form] form")
        |> render_submit(%{"form" => %{"note" => @note, "reason_kind" => "not_now"}})

        render_async(view)

        assert %{state: :answered, answer: %{"answer" => "rejected", "note" => @note}} =
                 answered = stored(ctx.site, card.id)

        assert answered.answered_by_id == reader.id
      end
    end

    test "has no button for whoever reads it veiled, and a press sent all the same does nothing",
         ctx do
      %{card: %{id: id} = card} = asked!(ctx)
      [read] = deck(ctx.colleague, :deck_waiting)
      view = open(ctx.colleague, @path <> "?card=" <> id)

      for button <- ~w(chosen-approve chosen-reject chosen-changes chosen-give phone-bar),
          do: refute(has_element?(view, "[data-testid=#{button}]"))

      for seen <- [read, card], event <- ~w(approve do_approve do_approve_anyway) do
        render_click(view, event, %{"id" => id, "version" => Press.version(seen)})
        assert %{state: :open, answered_by_id: nil} = stored(ctx.site, id)
      end

      html = view |> render() |> unmarked()
      for word <- @words, do: refute(html =~ word)
    end
  end

  describe "a post that changed since the card was asked" do
    defp retitled!(ctx, title) do
      ctx.post
      |> Ash.Changeset.for_update(:update, %{title: title},
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.update!()
    end

    test "is told on the open card, whose yes is of what stands there now, and not once it ended",
         ctx do
      %{card: %{id: id}} = asked!(ctx)
      retitled!(ctx, "Another supper")

      view = open(ctx.editor, @path <> "?card=" <> id)
      render_async(view)

      assert has_element?(
               view,
               "[data-testid=chosen-since]",
               "Changed since this was asked: title"
             )

      assert view |> render() |> unmarked() =~ "Another supper"

      # Whoever may not open the post learns no more of it by the change.
      veiled = open(ctx.colleague, @path <> "?card=" <> id)
      refute has_element?(veiled, "[data-testid=chosen-since]")
      refute veiled |> render() |> unmarked() =~ "Another supper"

      view |> element("[data-testid=chosen-approve]") |> render_click()
      render_async(view)
      assert %{state: :answered} = stored(ctx.site, id)

      view = open(ctx.editor, @path <> "?tab=answered&card=" <> id)
      refute view |> render() |> unmarked() =~ "Changed since"
      render_click(view, "look", %{"id" => id})
      refute view |> render() |> unmarked() =~ "Changed since"
    end

    test "leaves an ended card as it was asked", ctx do
      %{card: card} = asked!(ctx)
      refuse!(card, ctx.editor)
      retitled!(ctx, "Another supper")

      view = open(ctx.editor, @path <> "?tab=answered&card=" <> card.id)
      html = view |> render() |> unmarked()
      assert html =~ @old
      refute html =~ "Another supper"
      refute html =~ "Changed since"
      assert stored(ctx.site, card.id).decision == card.decision
    end
  end

  describe "the pages that show somebody else's cards" do
    test "say them as the one who looks may read them", ctx do
      %{card: waits} = asked!(ctx)
      %{card: answered} = asked!(ctx, %{"title" => @new})
      refuse!(answered, ctx.editor)
      person = %{id: ctx.editor.id, user: user(ctx.editor)}

      assert %{cards: [card]} = Page.waiting(person, ctx.site.id, 0, ctx.colleague)
      assert_unsaid(card)
      assert %{cards: [%{title: title}]} = Page.waiting(person, ctx.site.id, 0, ctx.editor)
      assert title == waits.title

      assert %{entries: [entry]} = Page.activity(person, ctx.site.id, "card", 0, ctx.colleague)
      assert_unsaid(entry)
      assert %{entries: [entry]} = Page.activity(person, ctx.site.id, "card", 0, ctx.master)
      assert entry.text =~ @old

      assert %{cards: [shared]} = Tiles.compute(ctx.site.id)
      assert_unsaid(shared)

      assert {:ok, %{cards: [mine]}} = Overview.Page.waiting(user(ctx.colleague))
      assert_unsaid(mine)
    end
  end

  describe "the bell and the email" do
    test "say the post's name to the card's person alone", ctx do
      MishkaCmsCore.Settings.put(Settings.keys().channels, ["admin", "email"],
        site_id: ctx.site.id
      )

      mailbox()
      %{card: card} = asked!(ctx)
      drain()

      told =
        Notification
        |> Ash.Query.filter(type == "automation:card:new" and metadata["wait_id"] == ^card.id)
        |> Ash.read!(authorize?: false, tenant: ctx.site.id)
        |> Map.new(&{&1.user_id, &1.body})

      assert told[ctx.writer.id] == card.title
      others = Map.delete(told, ctx.writer.id)
      assert MapSet.subset?(MapSet.new(plainly(ctx), & &1.id), MapSet.new(Map.keys(others)))
      assert_unsaid(others)

      for {:email, email} <- mailbox(), {_name, address} <- email.to do
        case address == to_string(ctx.writer.email) do
          true -> assert email.html_body =~ @old
          false -> assert_unsaid({email.subject, email.html_body, email.text_body})
        end

        send(self(), {:read, address})
      end

      for %{email: address} <- [ctx.writer | plainly(ctx)],
          address = to_string(address),
          do: assert_received({:read, ^address})

      rung = Notices.reminder(card, 30, DateTime.utc_now())
      for {%{body: body}, people} <- rung, do: Enum.each(people, &reminded(ctx, card, body, &1))
      assert [_two, _groups] = rung
    end
  end

  # The emails sent to this process so far.
  defp mailbox do
    receive do
      {:email, _email} = sent -> [sent | mailbox()]
    after
      0 -> []
    end
  end

  defp reminded(%{writer: %{id: id}}, card, body, %{id: id}), do: assert(body == card.title)
  defp reminded(_ctx, _card, body, _another), do: assert_unsaid(body)
end
