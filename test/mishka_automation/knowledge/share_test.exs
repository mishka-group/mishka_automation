# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.ShareTest do
  @moduledoc """
  Sharing (#235): nothing reaches wider until a person says so. A note for the whole site from
  someone who may not share notes waits narrow and asks; a person who may share approves it up to
  the place asked, never wider, or keeps it narrow, each through the request's card and with Undo;
  whoever asked may take it back; the look-again date brings an approved one back. Search follows
  every answer at once.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge

  require Ash.Query
  require Ecto.Query

  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.{Knowledge, KnowledgeNote, KnowledgeShareRequest, Wait}
  alias MishkaAutomation.Knowledge.{Share, ShareCard, ShareForms}

  doctest Share

  @writer ["admin:dashboard:automation:knowledge", "admin:dashboard:automation:knowledge:write"]

  setup :automation_site

  setup %{site: site, project: project, admin: admin} do
    {:ok, site_memory} = Knowledge.site_memory(site.id)

    project_memory =
      MishkaAutomation.KnowledgeMemory
      |> Ash.Query.filter(project_id == ^project.id)
      |> Ash.read_one!(actor: admin, tenant: site.id)

    ref = watch_telemetry([Share.asked_event(), Share.decided_event()])

    %{
      site_memory: site_memory,
      project_memory: project_memory,
      writer: reader(site, permissions: @writer),
      someone: reader(site),
      ref: ref
    }
  end

  defp request!(ctx, note, to, why \\ "More runs need it.") do
    KnowledgeShareRequest
    |> Ash.Changeset.for_create(:ask, %{note_id: note.id, to_scope: to, why: why},
      actor: ctx.admin,
      tenant: ctx.site.id
    )
    |> Ash.create!()
  end

  defp told(ctx, person) do
    MishkaCmsCore.Notify.Notification
    |> Ash.Query.filter(user_id == ^person.id and type == "automation:knowledge:share_answered")
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  defp member!(ctx, project, person) do
    MishkaAutomation.ProjectMember
    |> Ash.Changeset.for_create(
      :add,
      %{project_id: project.id, user_id: person.id, role: :viewer},
      actor: ctx.admin,
      tenant: ctx.site.id
    )
    |> Ash.create!()
  end

  describe "the note on its card" do
    setup ctx do
      note =
        note!(ctx.project_memory,
          title: "Refunds",
          text: "Refunds take ten days. password=lantern-9931-open",
          scope: :project,
          project_id: ctx.project.id,
          actor: ctx.admin
        )

      request = request!(ctx, note, :site)
      %{note: note, card: Ash.get!(Wait, request.card_id, tenant: ctx.site.id, authorize?: false)}
    end

    defp on_card(card, person),
      do: ShareCard.with_note(card, person).decision["look"]

    test "is its text of now, its memory and who will find it, a secret hidden, in one read's work",
         ctx do
      assert %{"on_card" => true, "rows" => rows} = on_card(ctx.card, ctx.admin)
      values = Map.new(rows, &{&1["name"], &1["value"]})
      assert values["Text"] =~ "Refunds take ten days."
      refute values["Text"] =~ "lantern-9931"
      assert values["Memory"] == ctx.project_memory.name
      assert values["Who will find it"] == "everyone on this site"

      ctx.note
      |> Ash.Changeset.for_update(:edit, %{text: "Refunds take twelve days."},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.update!()

      assert %{"rows" => [%{"value" => "Refunds take twelve days."} | _rest]} =
               on_card(ctx.card, ctx.admin)
    end

    test "is not shown to who may not read it, nor kept on the card", ctx do
      refute inspect(ctx.card.decision) =~ "Refunds take"

      for person <- [ctx.someone, reader(create_site!())] do
        assert %{"rows" => [], "title" => title} = on_card(ctx.card, person)
        assert title =~ "The note can no longer be read here"
      end

      answered = %{ctx.card | state: :answered}
      assert ShareCard.with_note(answered, ctx.admin) == answered
    end
  end

  defp reload(note), do: Ash.get!(KnowledgeNote, note.id, tenant: note.site_id, authorize?: false)

  defp workflow_note(ctx) do
    workflow =
      create_workflow!(%{project_id: ctx.project.id}, actor: ctx.admin, tenant: ctx.site.id)

    note!(ctx.project_memory,
      title: "Cite the changelog",
      text: "A release post cites the changelog.",
      scope: :workflow,
      workflow_id: workflow.id,
      actor: ctx.admin
    )
  end

  # The card an Undo took the answer from waits again, as a level card's Undo leaves it: no
  # answer on it, so Decisions lists it under Waiting and no longer under Answered.
  defp assert_card_open_again(request) do
    cards =
      MishkaAutomation.Wait
      |> Ash.Query.filter(purpose == :share)
      |> Ash.read!(tenant: request.site_id, authorize?: false)

    assert [card] = cards
    assert card.id == request.card_id

    assert %{state: :open, answer: nil, answer_kind: nil, answered_by_id: nil, then_text: nil} =
             card
  end

  describe "the places a request offers" do
    test "only places wider than the note, the one asked last, never wider than it", ctx do
      note = workflow_note(ctx)
      site_memory_id = ctx.site_memory.id

      assert [:project, :site] ==
               note
               |> Share.targets(ctx.project_memory, site_memory_id)
               |> Enum.map(& &1.scope)

      request = request!(ctx, note, :site)

      assert [%{scope: :project, memory_id: project_memory_id}, %{scope: :site}] =
               Share.options(request, note, ctx.project_memory, site_memory_id)

      assert project_memory_id == ctx.project_memory.id
      assert request.to_memory_id == site_memory_id

      assert_received {[:mishka_cms, :automation_knowledge, :share, :asked], _ref, %{count: 1},
                       %{from: "workflow", to: :site, answer: :open}}
    end

    test "a note of the whole site asks for nothing wider", ctx do
      note = note!(ctx.site_memory, title: "Tone", text: "Short sentences.", actor: ctx.admin)
      assert note.scope == :site and note.state == :fresh
      assert [] == Share.targets(note, ctx.site_memory, ctx.site_memory.id)

      assert {:error, %Ash.Error.Invalid{} = error} =
               KnowledgeShareRequest
               |> Ash.Changeset.for_create(:ask, %{note_id: note.id, to_scope: :site, why: "x"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.create()

      assert Exception.message(error) =~ "wider than where it is"
    end
  end

  describe "a note no project holds" do
    setup ctx do
      note =
        note!(ctx.site_memory,
          title: "Release checklist",
          text: "Tag, then publish the notes.",
          scope: :site,
          actor: ctx.writer
        )

      %{note: note, request: share_request(note)}
    end

    test "offers only the whole site while whoever asked is in no project", ctx do
      assert [[label: "The whole site", value: "site", description: _line]] =
               ShareForms.approve_options(ctx.request, ctx.note)
    end

    test "offers each project of whoever asked, and approving one moves it there", ctx do
      member!(ctx, ctx.project, ctx.writer)
      value = "project:" <> ctx.project_memory.id

      assert [project, site] = ShareForms.approve_options(ctx.request, ctx.note)
      assert project[:value] == value and project[:label] == ctx.project_memory.name
      assert site[:value] == "site"

      assert {:ok, %{state: :approved, decided_scope: :project} = decided} =
               decide_share(ctx.request, "approved", ctx.admin, to: value)

      assert decided.decided_memory_id == ctx.project_memory.id
      assert %{scope: :project, owner_id: nil, state: :fresh} = moved = reload(ctx.note)
      assert moved.memory_id == ctx.project_memory.id and moved.project_id == ctx.project.id
    end

    test "a site admin cannot pick another site's project", ctx do
      member!(ctx, ctx.project, ctx.writer)
      other = automation_site(%{})

      other_memory =
        MishkaAutomation.KnowledgeMemory
        |> Ash.Query.filter(project_id == ^other.project.id)
        |> Ash.read_one!(actor: other.admin, tenant: other.site.id)

      assert {:error, _refused} =
               decide_share(ctx.request, "approved", ctx.admin, to: "project:" <> other_memory.id)

      assert %{state: :open} = share_request(ctx.note)
      assert %{scope: :personal} = moved = reload(ctx.note)
      assert moved.memory_id == ctx.site_memory.id
    end
  end

  describe "a note for the whole site" do
    test "is found only by its writer until a person approves it, then by the site", ctx do
      note =
        note!(ctx.site_memory,
          title: "Tenancy rule",
          text: "Every query names its site.",
          scope: :site,
          actor: ctx.writer
        )

      assert %{scope: :personal, state: :fresh} = note
      assert note.owner_id == ctx.writer.id

      request = share_request(note)
      assert %{origin: :kept, to_scope: :site, state: :open} = request
      assert request.to_memory_id == ctx.site_memory.id

      assert %{purpose: :share, state: :open} =
               Ash.get!(Wait, request.card_id, tenant: ctx.site.id, authorize?: false)

      index!(ctx.site)
      ctx.writer |> search("tenancy rule", site_id: ctx.site.id) |> assert_found(note)
      ctx.someone |> search("tenancy rule", site_id: ctx.site.id) |> refute_found(note)

      assert {:ok, %{state: :approved, decided_scope: :site} = decided} =
               decide_share(request, "approved", ctx.admin, note: "True for every workflow")

      assert decided.answer_reason == "True for every workflow"
      assert %DateTime{} = decided.look_again_at
      assert %{scope: :site, owner_id: nil, state: :fresh} = reload(note)

      # No index job runs: the pieces took the new place in the answer's own transaction.
      ctx.someone |> search("tenancy rule", site_id: ctx.site.id) |> assert_found(note)

      assert_received {[:mishka_cms, :automation_knowledge, :share, :decided], _ref, _m,
                       %{from: "personal", to: :site, answer: :approved}}

      assert [notice] = told(ctx, ctx.writer)
      assert notice.title == "Your note was shared wider"
      assert notice.body == ~s("Tenancy rule" is shared with everyone on this site.)
    end

    test "Keep narrow leaves it where it is; Undo opens the request and its card again", ctx do
      note =
        note!(ctx.site_memory, title: "Draft", text: "Not yet.", scope: :site, actor: ctx.writer)

      request = share_request(note)

      assert {:ok, %{state: :kept_narrow, answer_reason: "Only mine"} = kept} =
               decide_share(request, "rejected", ctx.admin, note: "Only mine")

      assert %{scope: :personal} = reload(note)
      assert nil == share_request(note)

      assert {:error, _refused} = MishkaAutomation.Scope.update(kept, :undo, %{}, ctx.writer)

      assert {:ok, %{state: :open} = again} =
               MishkaAutomation.Scope.update(kept, :undo, %{}, ctx.admin)

      assert again.card_id == request.card_id
      assert is_nil(again.decided_by_id)
      assert_card_open_again(again)
    end

    test "Undo of an approval puts the note back where the request found it", ctx do
      note =
        note!(ctx.site_memory,
          title: "Prices",
          text: "Ten a month.",
          scope: :site,
          actor: ctx.writer
        )

      request = share_request(note)
      {:ok, approved} = decide_share(request, "approved", ctx.admin)
      assert %{scope: :site} = reload(note)

      assert {:ok, %{state: :open} = again} =
               MishkaAutomation.Scope.update(approved, :undo, %{}, ctx.admin)

      assert again.card_id == request.card_id
      assert_card_open_again(again)

      assert %{scope: :personal, owner_id: owner_id} = reload(note)
      assert owner_id == ctx.writer.id

      index!(ctx.site)
      ctx.someone |> search("prices", site_id: ctx.site.id) |> refute_found(note)
    end

    test "a held note of a person's own asks to be kept, never to be shared with them" do
      assert unmarked(ShareCard.title_for_anyone(%{"to" => "personal"})) ==
               "A note asks to be kept for its owner alone"

      assert Share.shared(:project) == "shared with the project"

      asked = %{purpose: :share, decision: %{"to" => "personal"}}

      assert unmarked(Card.answered_text(asked, :approved)) ==
               "Approved. It is kept for its owner alone."
    end

    test "Undo leaves a note where a person moved it since, and so does Keep narrow", ctx do
      note =
        note!(ctx.site_memory, title: "Moved", text: "Mine.", scope: :site, actor: ctx.writer)

      {:ok, approved} = note |> share_request() |> decide_share("approved", ctx.admin)

      # Asked from a project, shared with the site, then moved to its owner's own notebook.
      Ash.Seed.update!(approved, %{
        from: Map.merge(approved.from, %{"scope" => "project", "project_id" => ctx.project.id})
      })

      {:ok, notebook} = Knowledge.notebook(ctx.writer)

      place = %{scope: :personal, memory_id: notebook.id, owner_id: ctx.writer.id}
      note |> reload() |> Ash.Seed.update!(place)
      approved = Ash.reload!(approved, authorize?: false)

      assert undo_of(approved, ctx) == "This note was moved since, so nothing was undone."
      assert ^place = note |> reload() |> Map.take(Map.keys(place))
      assert %{state: :approved} = Ash.reload!(approved, authorize?: false)

      # Asked again on its look-again date, and kept narrow: it is where its owner put it.
      {:ok, again} =
        approved
        |> Ash.Changeset.for_update(:look_again, %{}, authorize?: false, tenant: ctx.site.id)
        |> Ash.update()

      again = Ash.Seed.update!(again, %{owner_asked: true})

      assert {:ok, %{state: :kept_narrow}} =
               decide_share(again, "rejected", ctx.admin, note: "No.")

      assert ^place = note |> reload() |> Map.take(Map.keys(place))
    end

    test "a person who may not share notes cannot decide it", ctx do
      note =
        note!(ctx.site_memory, title: "Rule", text: "One rule.", scope: :site, actor: ctx.writer)

      request = share_request(note)

      assert {:error, _refused} = decide_share(request, "approved", ctx.writer)
      assert {:error, _refused} = decide_share(request, "approved", ctx.someone)
      assert %{state: :open} = share_request(note)
      assert %{scope: :personal} = reload(note)
    end

    test "a person who may share notes decides it without the Decisions area", ctx do
      note =
        note!(ctx.site_memory, title: "Rule", text: "One rule.", scope: :site, actor: ctx.writer)

      sharer =
        reader(ctx.site,
          permissions: [
            "admin:dashboard:automation:knowledge",
            "admin:dashboard:automation:knowledge:share"
          ]
        )

      assert {:ok, %{state: :approved}} =
               note |> share_request() |> decide_share("approved", sharer)

      assert %{scope: :site} = reload(note)
    end

    test "whoever asked takes it back and the card closes", ctx do
      note = note!(ctx.site_memory, title: "Mine", text: "Kept.", scope: :site, actor: ctx.writer)
      request = share_request(note)

      assert {:ok, %{state: :taken_back}} =
               MishkaAutomation.Scope.update(request, :take_back, %{}, ctx.writer)

      assert %{state: state} =
               Ash.get!(Wait, request.card_id, tenant: ctx.site.id, authorize?: false)

      assert state != :open
      assert %{scope: :personal} = reload(note)
    end
  end

  describe "an answer" do
    test "approves any place up to the one asked, and never a wider one", ctx do
      note = workflow_note(ctx)
      request = request!(ctx, note, :project)

      assert {:error, _wider} = decide_share(request, "approved", ctx.admin, to: "site")
      assert %{state: :open} = share_request(note)

      assert {:ok, %{decided_scope: :project}} =
               decide_share(request, "approved", ctx.admin, to: "project")

      assert %{scope: :project, workflow_id: nil} = reload(note)
    end

    test "approves narrower than asked", ctx do
      note = workflow_note(ctx)
      request = request!(ctx, note, :site)

      assert {:ok, %{decided_scope: :project}} =
               decide_share(request, "approved", ctx.admin, to: "project", again: "never")

      assert %{scope: :project, memory_id: memory_id} = reload(note)
      assert memory_id == ctx.project_memory.id
    end
  end

  describe "a held note" do
    test "a bot's note waits held and asks; approving it puts it in search", ctx do
      memory =
        MishkaAutomation.update_knowledge_memory!(ctx.site_memory, %{bot_notes_wait: true},
          actor: ctx.admin
        )

      hub = [context: %{shared: %{hub: %{client_id: Ash.UUID.generate()}}}]

      {:ok, note} =
        KnowledgeNote
        |> Ash.Changeset.for_create(
          :add,
          %{memory_id: memory.id, title: "From a bot", text: "A bot learned this.", scope: :site},
          [actor: ctx.admin, tenant: ctx.site.id] ++ hub
        )
        |> Ash.create()

      assert %{state: :needs_approval, added_through: :agent} = note
      assert %{origin: :held, to_scope: :site} = request = share_request(note)

      assert {:ok, _approved} = decide_share(request, "approved", ctx.admin)
      assert %{state: :fresh, held_reason: nil} = reload(note)

      index!(ctx.site)
      ctx.someone |> search("a bot learned", site_id: ctx.site.id) |> assert_found(note)
    end

    test "an agent's note in a personal notebook asks nobody: it stays held for its owner",
         ctx do
      {:ok, %{bot_notes_wait: true} = notebook} = Knowledge.notebook(ctx.writer)

      hub = [context: %{shared: %{hub: %{client_id: Ash.UUID.generate()}}}]

      {:ok, note} =
        KnowledgeNote
        |> Ash.Changeset.for_create(
          :add,
          %{memory_id: notebook.id, title: "From the hub", text: "An agent saved this."},
          [actor: ctx.writer, tenant: ctx.site.id] ++ hub
        )
        |> Ash.create()

      assert %{state: :needs_approval, scope: :personal, run_id: nil} = note
      assert share_request(note) == nil

      assert {:ok, %{state: :fresh, scope: :personal, held_reason: nil} = kept} =
               MishkaAutomation.Scope.update(note, :keep_mine, %{}, ctx.writer)

      assert kept.owner_id == ctx.writer.id
      assert kept.memory_id == notebook.id
    end
  end

  describe "Undo when the note was asked about again" do
    @since "This note was asked about again since, so this answer stays."

    test "only the newest answer is taken back: of a person's note, a project's and a held one",
         ctx do
      own = [memory: ctx.site_memory, scope: :site]
      projects = [memory: ctx.project_memory, scope: :project, actor: ctx.admin]

      held = [
        memory: ctx.site_memory,
        scope: :site,
        text: "Mail ann@example.com, 0044 20 7946 0958"
      ]

      for attrs <- [own, projects, held] do
        {memory, attrs} = Keyword.pop!(attrs, :memory)
        attrs = Keyword.merge([title: "Twice", text: "Asked twice.", actor: ctx.writer], attrs)
        note = note!(memory, attrs)
        asker = attrs[:actor]
        first = share_request(note) || ask!(ctx, note, asker)
        {:ok, narrow} = decide_share(first, "rejected", ctx.admin, note: "Too narrow")
        {:ok, approved} = ctx |> ask!(note, asker) |> decide_share("approved", ctx.admin)

        assert undo_of(narrow, ctx) == @since
        assert %{scope: :site} = reload(note)
        assert %{state: :kept_narrow} = Ash.reload!(narrow, authorize?: false)
        refute Ash.load!(approved, :asked_since, authorize?: false).asked_since

        assert undo_of(approved, ctx) == :open
        assert undo_of(narrow, ctx) == @since
      end
    end

    test "a request that was taken back changes nothing, so the answer before it still has its Undo",
         ctx do
      note = note!(ctx.site_memory, title: "Kept", text: "Mine.", scope: :site, actor: ctx.writer)

      {:ok, narrow} =
        note |> share_request() |> decide_share("rejected", ctx.admin, note: "Too narrow")

      later = ask!(ctx, note, ctx.writer)
      assert undo_of(narrow, ctx) == @since

      {:ok, _back} = MishkaAutomation.Scope.update(later, :take_back, %{}, ctx.writer)
      assert undo_of(narrow, ctx) == :open
    end

    test "a note asked about in the same moment is refused in words", ctx do
      note = note!(ctx.site_memory, title: "Race", text: "Mine.", scope: :site, actor: ctx.writer)

      {:ok, narrow} =
        note |> share_request() |> decide_share("rejected", ctx.admin, note: "Too narrow")

      undo =
        Ash.Changeset.for_update(narrow, :undo, %{}, actor: ctx.admin, tenant: ctx.site.id)

      ask!(ctx, note, ctx.writer)
      assert {:error, error} = Ash.update(undo)

      assert MishkaAutomation.Knowledge.Capture.sentence(error) ==
               "It already asks to be shared."
    end

    defp ask!(ctx, note, asker) do
      ask = %{note_id: note.id, to_scope: :site, why: "All need it."}

      {:ok, request} =
        MishkaAutomation.Scope.create(KnowledgeShareRequest, :ask, ask, asker, ctx.site.id)

      request
    end

    defp undo_of(request, ctx) do
      case MishkaAutomation.Scope.update(request, :undo, %{}, ctx.admin) do
        {:ok, %{state: state}} -> state
        {:error, error} -> MishkaAutomation.Knowledge.Capture.sentence(error)
      end
    end
  end

  describe "the look-again date" do
    test "brings an approved request back, asking for the place it was shared with", ctx do
      note =
        note!(ctx.site_memory, title: "Ages", text: "It ages.", scope: :site, actor: ctx.writer)

      {:ok, approved} = note |> share_request() |> decide_share("approved", ctx.admin)

      # The day comes: the test moves the date the answer set into the past.
      repo = Application.fetch_env!(:mishka_cms_core, :repo)
      past = DateTime.add(DateTime.utc_now(), -60)

      {1, _rows} =
        repo.update_all(
          Ecto.Query.from(r in "mishka_automation_knowledge_share_requests",
            where: r.id == type(^approved.id, :binary_id)
          ),
          set: [look_again_at: past]
        )

      AshOban.Test.schedule_and_run_triggers({KnowledgeShareRequest, :look_again},
        queue: :automation,
        with_safety: false
      )

      assert %{state: :open, again: 1, to_scope: :site} = again = share_request(note)
      assert again.card_id != approved.card_id

      assert [%{"what" => "approved", "scope" => "site", "by_id" => by}, %{"what" => "again"}] =
               again.past

      assert by == ctx.admin.id
      assert %{scope: :site, state: :fresh} = reload(note)

      assert_received {[:mishka_cms, :automation_knowledge, :share, :asked], _ref, _m,
                       %{answer: :again}}
    end

    test "waits while a newer request is open, and a newer approval takes its place", ctx do
      note =
        note!(ctx.project_memory, title: "Two", text: "Two.", scope: :project, actor: ctx.admin)

      {:ok, first} = ctx |> ask!(note, ctx.admin) |> decide_share("approved", ctx.admin)
      come!(first)
      note |> reload() |> Ash.Seed.update!(%{scope: :project, memory_id: ctx.project_memory.id})
      newer = ask!(ctx, note, ctx.admin)

      look_again()
      assert share_request(note).id == newer.id

      {:ok, _approved} = decide_share(newer, "approved", ctx.admin)
      look_again()
      assert nil == share_request(note)
    end

    defp come!(approved) do
      Ash.Seed.update!(approved, %{look_again_at: DateTime.add(DateTime.utc_now(), -60)})
    end

    defp look_again do
      AshOban.Test.schedule_and_run_triggers({KnowledgeShareRequest, :look_again},
        queue: :automation,
        with_safety: false
      )
    end
  end
end
