# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.OwnNoteCardTest do
  @moduledoc """
  The card of an agent that wants to keep or change a note only one person reads
  (`MishkaAutomation.Knowledge.OwnCall`) is that person's: they read it whole and say yes. Everyone
  else who could answer it, whatever rights they hold, reads one plain sentence and may end it.
  """
  use MishkaAutomation.Test.KnowledgePageCase
  use MishkaAutomation.Test.HubToolCase

  import MishkaAutomation.Test.Knowledge, only: [reader: 2]

  require Ash.Query

  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.Hub.{Asked, Call}
  alias MishkaAutomation.{KnowledgeNote, People, Scope, Wait}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Decisions.Index
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Notify.Notification

  @moduletag :capture_log

  @writer [
    "admin:dashboard:automation:decision",
    "admin:dashboard:automation:knowledge",
    "admin:dashboard:automation:knowledge:write"
  ]

  @save "knowledge.save"
  @edit "automation:knowledge_note:edit"

  @title "Harvest rota"
  @text "Forty lanterns by the gate"
  @words [@title, "lanterns"]

  @only "This is about something only the person it acts as may read, so only they can say yes. You can end it."

  setup ctx do
    {:ok, _set} =
      StandIns.set_tool_policy(
        ctx.master,
        ctx.site.id,
        %{name: @save, missing?: false, locked?: false},
        :ask
      )

    %{
      owner: reader(ctx.site, permissions: @writer),
      # Holds every right the owner holds.
      twin: reader(ctx.site, permissions: @writer),
      # Holds all of Automation, so reads every card of the site.
      chief: reader(ctx.site, permissions: ["admin:dashboard:automation:*"]),
      stranger: reader(create_site!(), permissions: ["admin:dashboard:automation:*"])
    }
  end

  defp others(ctx), do: [ctx.chief, ctx.master]

  defp hub(ctx), do: caller(ctx.owner, ctx.site.id, read_only: false, client_name: "Claude Code")

  defp input(more \\ %{}), do: Map.merge(%{"title" => @title, "text" => @text}, more)

  defp asked!(ctx, tool \\ @save, args \\ %{"input" => %{"title" => @title, "text" => @text}}) do
    hub = hub(ctx)
    assert {:asked, %{card: id, call: call}} = call_tool(hub, tool, args)
    %{card: stored(ctx, id), hub: hub, call: call}
  end

  defp stored(ctx, id), do: Ash.get!(Wait, id, authorize?: false, tenant: ctx.site.id)

  # A card of before the calls said whose they are.
  defp older!(card),
    do: Ash.Seed.update!(card, %{decision: Map.drop(card.decision, ["own", "own_of"])})

  defp notes(ctx, title \\ @title),
    do:
      KnowledgeNote
      |> Ash.Query.filter(title == ^title)
      |> Ash.read!(authorize?: false, tenant: ctx.site.id)

  defp read(person, id) do
    Wait
    |> Ash.Query.for_read(:deck_waiting, %{}, actor: person, tenant: person.site_id)
    |> Ash.Query.filter(id == ^id)
    |> Ash.read_one!()
  end

  defp deck(person),
    do:
      [actor: person, tenant: person.site_id]
      |> MishkaAutomation.deck_waiting!()
      |> Enum.map(& &1.id)

  defp answer(card, person, answer),
    do: Scope.update(card, :answer, %{answer: %{"answer" => answer, "note" => "No."}}, person)

  defp said(value), do: value |> inspect(limit: :infinity, printable_limit: :infinity)

  defp assert_unsaid(value) do
    said = said(value)
    for word <- @words, do: refute(said =~ word, "#{word} is said: #{said}")
    value
  end

  defp open(person, id) do
    address = Index.address(%{"tab" => "waiting", "card" => id})
    {:ok, view, _html} = live(log_in(build_conn_for_host(), person), address)
    render_async(view)
    view
  end

  defp own_note!(ctx, scope \\ :personal) do
    note = note!(ctx, title: @title, text: @text, actor: ctx.owner)
    assert note.scope == :personal
    if scope == :personal, do: note, else: Ash.Seed.update!(note, %{scope: scope, owner_id: nil})
  end

  defp assert_theirs_alone(ctx, card, sentence) do
    for person <- others(ctx) do
      assert %{hub_lock: :own} = read = read(person, card.id)
      assert_unsaid(read)
      assert unmarked(read.title) == sentence
      assert Card.veiled_text(read) =~ "Only the person this agent acts as"
      assert {:error, refused} = answer(read, person, "approved")
      assert Exception.message(refused) =~ @only
    end

    assert %{hub_lock: :none} = mine = read(ctx.owner, card.id)
    assert {mine.title, mine.decision} == {card.title, card.decision}
    assert stored(ctx, card.id).state == :open
  end

  describe "an agent that wants to keep a note in its person's own notebook" do
    test "tells it to that person alone, whatever rights another holds", ctx do
      %{card: card} = asked!(ctx)
      assert card.decision["own"] and said(card) =~ @title

      assert_theirs_alone(
        ctx,
        card,
        "An agent wants to keep a note in #{card.decision["own_of"]}'s own notebook"
      )
    end

    test "is kept in the notebook by their yes", ctx do
      %{card: card, hub: hub, call: call} = asked!(ctx)
      view = open(ctx.owner, card.id)
      assert view |> render() |> unmarked() =~ @text
      view |> element("[data-testid=chosen-approve]") |> render_click()

      assert {:ok, %{"scope" => "personal"}} = Call.status(hub, call)
      assert [%{scope: :personal, owner_id: owner_id}] = notes(ctx)
      assert owner_id == ctx.owner.id
    end

    test "says one plain sentence on the page to who may only end it", ctx do
      for person <- others(ctx) do
        %{card: card, hub: hub, call: call} = asked!(ctx)
        view = open(person, card.id)
        page = view |> element("[data-testid=decisions-page]") |> render() |> unmarked()
        for word <- @words, do: refute(page =~ word)
        assert page =~ "own notebook"
        assert has_element?(view, "[data-testid=chosen-locked]", "You can end it.")

        for button <- ~w(approve reject change),
            do: refute(has_element?(view, "[data-testid=chosen-#{button}]"))

        assert view |> element("[data-testid=chosen-close]") |> render() =~ "End it"
        view |> element("[data-testid=chosen-close]") |> render_click()

        assert %{state: :answered, answer: %{"answer" => "rejected"}} = stored(ctx, card.id)
        assert {:refused, _ended} = Call.status(hub, call)
        assert notes(ctx) == []
      end
    end

    test "stands after every card a person can answer, for who may only end it", ctx do
      %{card: theirs} = asked!(ctx)
      %{card: mine} = asked!(%{ctx | owner: ctx.chief})
      Ash.Seed.update!(theirs, %{until: DateTime.add(DateTime.utc_now(), 60)})

      assert deck(ctx.chief) == [mine.id, theirs.id]
      assert deck(ctx.owner) == [theirs.id]
    end

    test "names its person alone under who may answer, a new card and an older one", ctx do
      %{card: card} = asked!(ctx)
      name = card.decision["own_of"]

      for card <- [card, older!(card)], person <- [ctx.owner | others(ctx)] do
        view = open(person, card.id)
        assert view |> element("[data-testid=chosen-who]") |> render() =~ name
        refute has_element?(view, "[data-testid=chosen-who]", "Anyone who")

        assert has_element?(
                 view,
                 "[data-testid=chosen-others]",
                 "Others who answer such cards can only end it."
               )
      end
    end

    test "a master is a word of its sentence, not a name" do
      sentence =
        Asked.title_for_anyone(%{
          "own" => true,
          "own_of" => People.a_master(),
          "tool" => @save
        })

      assert unmarked(sentence) == "An agent wants to keep a note in a master's own notebook"
    end

    test "says no word of it to another person's agent", ctx do
      %{card: %{id: id}} = asked!(ctx)

      for person <- others(ctx) do
        assert %{"records" => [%{"id" => ^id}]} =
                 person
                 |> caller(ctx.site.id)
                 |> call_tool("automation:wait:deck_waiting", %{})
                 |> assert_allowed()
                 |> assert_unsaid()
      end

      Extensions.mark_installed!(ctx.stranger.site_id, :mishka_automation, "0.0.1")
      stranger = caller(ctx.stranger, ctx.stranger.site_id)

      assert %{"records" => []} =
               stranger |> call_tool("automation:wait:deck_waiting", %{}) |> assert_allowed()

      assert read(ctx.stranger, id) == nil
    end

    test "waits for who may answer cards when its person cannot, and they may only end it", ctx do
      quiet = reader(ctx.site, permissions: @writer -- ["admin:dashboard:automation:decision"])
      %{card: card, hub: hub, call: call} = asked!(%{ctx | owner: quiet})

      for person <- [ctx.twin | others(ctx)] do
        assert %{hub_lock: :own} = person |> read(card.id) |> assert_unsaid()
        assert {:error, _refused} = answer(card, person, "approved")
      end

      assert {:ok, %{state: :answered}} = answer(card, ctx.twin, "rejected")
      assert {:refused, _ended} = Call.status(hub, call)
      assert notes(ctx) == []
    end

    test "is given to nobody else, and rings with its title for its person alone", ctx do
      %{card: card} = asked!(ctx)
      assert {:error, _refused} = Scope.update(card, :give, %{to_id: ctx.twin.id}, ctx.owner)

      drain()

      bells =
        Notification
        |> Ash.Query.filter(contains(type, "automation:"))
        |> Ash.read!(authorize?: false, tenant: ctx.site.id)

      {_theirs, elsewhere} = Enum.split_with(bells, &(&1.user_id == ctx.owner.id))
      assert_unsaid(elsewhere)
    end

    test "is theirs too when it names their own memory, or asks for a site they may not share with",
         ctx do
      %{card: %{decision: %{"own" => true}}} =
        asked!(ctx, @save, %{
          "input" => input(%{"memory_id" => ctx.memory.id, "scope" => "site"})
        })

      %{memory_id: notebook} = own_note!(ctx)

      assert %{card: %{decision: %{"own" => true}}} =
               asked!(ctx, @save, %{"input" => input(%{"memory_id" => notebook})})
    end
  end

  test "a note for the site from who may share it is shown as any change is", ctx do
    sharer =
      reader(ctx.site, permissions: ["admin:dashboard:automation:knowledge:share" | @writer])

    %{card: card} =
      asked!(%{ctx | owner: sharer}, @save, %{
        "input" => input(%{"memory_id" => ctx.memory.id, "scope" => "site"})
      })

    assert card.decision["own"] == false
    assert %{hub_lock: :none, title: title} = read(ctx.chief, card.id)
    assert title == card.title
  end

  test "with leave to run alone it keeps the note and opens no card", ctx do
    {:ok, _set} =
      StandIns.set_tool_policy(
        ctx.master,
        ctx.site.id,
        %{name: @save, missing?: false, locked?: false},
        :alone
      )

    assert %{"scope" => "personal"} =
             ctx |> hub() |> call_tool(@save, %{"input" => input()}) |> assert_allowed()

    assert Ash.read!(Wait, authorize?: false, tenant: ctx.site.id) == []
  end

  describe "an agent that wants to change a note" do
    setup ctx do
      {:ok, _set} =
        StandIns.set_tool_policy(
          ctx.master,
          ctx.site.id,
          %{name: @edit, missing?: false, locked?: false},
          :ask
        )

      :ok
    end

    defp change!(ctx, note, text \\ "No lanterns at all."),
      do: asked!(ctx, @edit, %{"id" => note.id, "input" => %{"text" => text}})

    test "of its person's own tells it to them alone", ctx do
      note = own_note!(ctx)
      %{card: card} = change!(ctx, note)

      assert_theirs_alone(
        ctx,
        card,
        "An agent wants to change a note in #{card.decision["own_of"]}'s own notebook"
      )
    end

    test "that was the site's and is one person's own since is theirs from then on", ctx do
      note = own_note!(ctx, :site)
      %{card: card} = change!(ctx, note)
      assert card.decision["own"] == false
      assert %{hub_lock: :none} = read(ctx.chief, card.id)

      Ash.Seed.update!(note, %{scope: :personal, owner_id: ctx.owner.id})
      for person <- others(ctx), do: assert(%{hub_lock: :own} = read(person, card.id))

      # And one shared since stays closed.
      %{card: card} = change!(ctx, note, "Fifty lanterns.")
      assert card.decision["own"]
      Ash.Seed.update!(note, %{scope: :site, owner_id: nil})
      for person <- others(ctx), do: assert(%{hub_lock: :own} = read(person, card.id))
    end
  end

  test "a card of before the calls said whose they are is closed as an own one", ctx do
    %{card: card} = asked!(ctx)
    card = older!(card)

    for person <- others(ctx) do
      assert %{hub_lock: :own, title: "An agent wants to " <> _more} =
               person |> read(card.id) |> assert_unsaid()
    end

    assert %{hub_lock: :none} = read(ctx.owner, card.id)
  end
end
