# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.KnowledgeSharePageTest do
  @moduledoc """
  Sharing on the pages (#235): Knowledge's "Asking to be shared wider" with Approve, Keep narrow
  and Take it back, each with its message and Undo; the note page's Ask to share it wider, its
  pill and history, and the truth a held note's page tells; a run's "What it read" opening the
  notes it read. As a master and as a site admin.
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Knowledge,
    only: [memory!: 2, decide_share: 4, index!: 1, reader: 2, share_request: 1]

  require Ash.Query

  alias MishkaAutomation.Knowledge.Reader
  alias MishkaAutomation.KnowledgeNote
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Decisions.Index, as: Decisions

  @writer ["admin:dashboard:automation:knowledge", "admin:dashboard:automation:knowledge:write"]
  @draft %{
    "meta" => %{"name" => "Answers"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "all", "name" => "All"}],
    "steps" => [
      %{
        "id" => "one",
        "group" => "all",
        "type" => "condition",
        "name" => "One",
        "settings" => %{"rules" => [%{"path" => "trigger.type", "op" => "not_empty"}]}
      }
    ]
  }

  setup ctx do
    writer = reader(ctx.site, permissions: @writer)
    project = create_project!(%{name: "Content"}, actor: ctx.master, tenant: ctx.site.id)
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(ctx.site.id)

    %{
      writer: writer,
      writer_conn: log_in(build_conn_for_host(), writer),
      project: project
    }
  end

  defp reload(note), do: Ash.get!(KnowledgeNote, note.id, tenant: note.site_id, authorize?: false)

  defp toast?(view, text),
    do:
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-role=gervaz-toast]")
      |> Enum.any?(&(&1 |> LazyHTML.text() |> unmarked() |> String.contains?(text)))

  defp titles(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=knowledge-note-title]")
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.trim()))
  end

  defp history(view) do
    lines =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=knowledge-note-history]")

    lines
    |> LazyHTML.attribute("data-kind")
    |> Enum.zip(Enum.map(lines, &(&1 |> LazyHTML.text() |> unmarked())))
  end

  defp asked!(ctx, title) do
    note!(ctx, title: title, text: "Every query names its site.", scope: :site, actor: ctx.writer)
  end

  describe "Asking to be shared wider" do
    test "a person who may share approves it, and Undo opens it again", ctx do
      note = asked!(ctx, "Tenancy rule")

      for conn <- [ctx.master_conn, ctx.site_admin_conn] do
        {:ok, view, _html} = open_knowledge(conn)

        assert has_element?(
                 view,
                 "[data-testid=knowledge-share-count][data-count='1']",
                 "1 waiting"
               )

        assert has_element?(view, "[data-testid=knowledge-number-asking] .mk-tick", "1")

        assert has_element?(
                 view,
                 "[data-testid=knowledge-share-row][data-origin=kept]",
                 "Tenancy rule"
               )

        assert has_element?(view, "[data-testid=knowledge-share-now]", "Yours alone")
        assert has_element?(view, "[data-testid=knowledge-share-want]", "Site")
        assert has_element?(view, "[data-testid=knowledge-share-approve]")
        refute has_element?(view, "[data-testid=knowledge-share-take-back]")
      end

      {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
      view |> element("[data-testid=knowledge-share-approve]") |> render_click()
      assert has_element?(view, "#knowledge-share-approve-window", "Tenancy rule")

      view
      |> form("#knowledge-share-approve-window form")
      |> render_submit(%{"form" => %{"to_scope" => "site", "again" => "90", "why" => "For all"}})

      assert toast?(
               view,
               ~s("Tenancy rule" is shared with everyone on this site. Runs can read it from now on.)
             )

      assert %{scope: :site, state: :fresh} = reload(note)
      assert nil == share_request(note)
      refute has_element?(view, "[data-testid=knowledge-share-row]")

      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      assert toast?(view, "The answer was taken back. The request is open again.")
      assert %{scope: :personal} = reload(note)
      assert %{state: :open} = share_request(note)

      # Decisions lists the card as waiting again, as a level card's Undo leaves it, and no
      # longer as an approval.
      for {tab, shown?} <- [{"answered", false}, {"waiting", true}] do
        {:ok, decisions, _html} = live(ctx.master_conn, Decisions.address(%{"tab" => tab}))
        render_async(decisions)

        assert has_element?(decisions, "[data-testid=deck-card]", "Tenancy rule") == shown?,
               tab
      end
    end

    test "Keep narrow asks first, keeps the reason, and Undo brings it back", ctx do
      note = asked!(ctx, "Draft rule")
      {:ok, view, _html} = open_knowledge(ctx.master_conn)

      view |> element("[data-testid=knowledge-share-narrow]") |> render_click()
      assert view |> render() |> unmarked() =~ "Draft rule&quot; narrow?"

      view |> form("[data-role=admin-question] form", %{"reason" => " "}) |> render_submit()
      assert has_element?(view, "[data-role=admin-question-reason]")
      assert %{state: :open} = share_request(note)

      render_submit(view, "question_confirm", %{"reason" => "Only mine for now"})

      assert toast?(view, ~s("Draft rule" stays yours alone.))

      assert %{state: :kept_narrow, answer_reason: "Only mine for now"} =
               Ash.read_one!(MishkaAutomation.KnowledgeShareRequest,
                 tenant: ctx.site.id,
                 authorize?: false
               )

      # The rows are read again in their own time once the page heard of the answer.
      render_async(view)
      assert has_element?(view, "[data-testid=knowledge-share-empty]", "No request is open")

      assert has_element?(
               view,
               "[data-testid=knowledge-share-count][data-count='0']",
               "all decided"
             )

      assert %{scope: :personal} = reload(note)

      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      # Undo is a message the toast sends to the page; the next render follows it.
      render(view)
      assert %{state: :open} = share_request(note)
    end

    test "a second tab answering a request answered meanwhile is told someone already did",
         ctx do
      note = asked!(ctx, "Two tabs")
      {:ok, first, _html} = open_knowledge(ctx.site_admin_conn)
      {:ok, second, _html} = open_knowledge(ctx.site_admin_conn)

      for view <- [first, second],
          do: view |> element("[data-testid=knowledge-share-approve]") |> render_click()

      first
      |> form("#knowledge-share-approve-window form")
      |> render_submit(%{"form" => %{"to_scope" => "site", "again" => "90", "why" => ""}})

      html =
        second
        |> form("#knowledge-share-approve-window form")
        |> render_submit(%{"form" => %{"to_scope" => "site", "again" => "90", "why" => ""}})
        |> unmarked()

      assert html =~
               "Someone already answered this request. It is shared with everyone on this site."

      refute html =~ "This card is not here any more."
      assert %{scope: :site} = reload(note)
    end

    test "Keep narrow in a second tab after an answer says someone already answered", ctx do
      asked!(ctx, "Narrow twice")
      {:ok, first, _html} = open_knowledge(ctx.master_conn)
      {:ok, second, _html} = open_knowledge(ctx.master_conn)

      for view <- [first, second],
          do: view |> element("[data-testid=knowledge-share-narrow]") |> render_click()

      render_submit(first, "question_confirm", %{"reason" => "Not now"})
      render_submit(second, "question_confirm", %{"reason" => "Not now"})

      assert toast?(second, "Someone already answered this request. It stays yours alone.")
      refute toast?(second, "This card is not here any more.")
    end

    test "whoever asked sees their own and takes it back; nobody else's", ctx do
      asked!(ctx, "Mine to share")
      other = reader(ctx.site, permissions: @writer)
      note!(ctx, title: "Theirs", text: "Not mine.", scope: :site, actor: other)

      {:ok, view, _html} = open_knowledge(ctx.writer_conn)
      assert has_element?(view, "[data-testid=knowledge-share-row]", "Mine to share")
      refute has_element?(view, "[data-testid=knowledge-share-row]", "Theirs")
      refute has_element?(view, "[data-testid=knowledge-share-approve]")

      view |> element("[data-testid=knowledge-share-take-back]") |> render_click()
      assert toast?(view, "The request was taken back.")
      refute has_element?(view, "[data-testid=knowledge-share-row]")
    end
  end

  describe "the note page" do
    test "Ask to share it wider sends a request; the pill and the history say it waits", ctx do
      workflow =
        create_workflow!(%{project_id: ctx.project.id}, actor: ctx.master, tenant: ctx.site.id)

      memory =
        MishkaAutomation.KnowledgeMemory
        |> Ash.Query.filter(project_id == ^ctx.project.id)
        |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

      note =
        note!(ctx,
          title: "Cite the changelog",
          text: "A release post cites the changelog.",
          memory: memory,
          scope: :workflow,
          workflow_id: workflow.id,
          actor: ctx.master
        )

      {:ok, view, _html} = open_knowledge(ctx.master_conn, :note, note, tab: "sharing")
      view |> element("[data-testid=knowledge-note-head-share]") |> render_click()
      assert has_element?(view, "#knowledge-share-ask-window", "Ask to share this note wider")

      view
      |> form("#knowledge-share-ask-window form")
      |> render_submit(%{"form" => %{"to_scope" => "site", "why" => "Every workflow needs it."}})

      assert toast?(view, "Asked.")

      assert %{origin: :asked, to_scope: :site, why: "Every workflow needs it."} =
               share_request(note)

      assert has_element?(view, "[data-testid=knowledge-note-state]", "Asks to be shared")
      render_async(view)

      assert has_element?(
               view,
               "[data-testid=knowledge-note-history][data-kind=share_open]",
               "Whoever may share notes can read it on its card until it is decided."
             )

      refute has_element?(view, "[data-testid=knowledge-note-head-share]")

      view |> element("[data-testid=knowledge-note-take-back]") |> render_click()
      assert toast?(view, "The request was taken back.")
      assert nil == share_request(note)
    end

    test "its history names the master who answered to that master, with Undo for ten minutes",
         ctx do
      note = asked!(ctx, "Own answer")
      {:ok, view, _html} = open_knowledge(ctx.master_conn)
      view |> element("[data-testid=knowledge-share-approve]") |> render_click()

      view
      |> form("#knowledge-share-approve-window form")
      |> render_submit(%{"form" => %{"to_scope" => "site", "again" => "90", "why" => ""}})

      {:ok, page, _html} = open_knowledge(ctx.master_conn, :note, note, tab: "sharing")
      render_async(page)

      line =
        page
        |> element("[data-testid=knowledge-note-history][data-kind=share_approved]")
        |> render()
        |> unmarked()

      assert line =~ "Approved by " <> MishkaAutomation.People.display(ctx.master)
      refute line =~ "A master"

      {:ok, other, _html} = open_knowledge(ctx.site_admin_conn, :note, note, tab: "sharing")
      render_async(other)
      refute has_element?(other, "[data-testid=knowledge-note-share-undo]")

      page |> element("[data-testid=knowledge-note-share-undo]") |> render_click()
      assert toast?(page, "The answer was taken back. The request is open again.")
      assert %{scope: :personal} = reload(note)
      assert %{state: :open} = share_request(note)
    end

    test "of two answers only the newest has Undo; an Undo of the older, pressed late, says why",
         ctx do
      note = note!(ctx, title: "Twice", text: "Mine.", scope: :personal, actor: ctx.master)

      decided = fn answer ->
        {:ok, request} =
          MishkaAutomation.KnowledgeShareRequest
          |> Ash.Changeset.for_create(
            :master_ask,
            %{note_id: note.id, to_scope: :site, why: "All need it.", site_id: ctx.site.id},
            actor: ctx.master
          )
          |> Ash.create!()
          |> MishkaAutomation.Test.Knowledge.decide_share(answer, ctx.master, note: "Read it")

        request
      end

      undo = fn kind ->
        "[data-testid=knowledge-note-history][data-kind=#{kind}] [data-testid=knowledge-note-share-undo]"
      end

      narrow = decided.("rejected")
      {:ok, elsewhere, _html} = open_knowledge(ctx.master_conn, :note, note, tab: "sharing")
      render_async(elsewhere)
      assert has_element?(elsewhere, undo.("share_narrow"))

      approved = decided.("approved")
      send(elsewhere.pid, {:toast_undo, {:knowledge_share_undo, narrow.id}})
      assert toast?(elsewhere, "This note was asked about again since, so this answer stays.")
      assert %{scope: :site} = reload(note)

      {:ok, page, _html} = open_knowledge(ctx.master_conn, :note, note, tab: "sharing")
      render_async(page)
      refute has_element?(page, undo.("share_narrow"))
      assert has_element?(page, undo.("share_approved") <> "[phx-value-id='#{approved.id}']")
    end

    test "its history keeps every answer, undo and take-back, with who, when and why",
         ctx do
      note = asked!(ctx, "Told in full")
      request = share_request(note)
      update = &MishkaAutomation.Scope.update(&1, &2, %{}, &3)

      for {answer, why} <- [{"rejected", "Too narrow a case"}, {"approved", "Now it is general"}] do
        request
        |> decide_share(answer, ctx.site_admin, note: why)
        |> elem(1)
        |> update.(:undo, ctx.site_admin)
      end

      {:ok, _request} = note |> share_request() |> update.(:take_back, ctx.writer)
      admin = MishkaAutomation.People.display(ctx.site_admin)
      writer = MishkaAutomation.People.display(ctx.writer)

      {:ok, view, _html} = open_knowledge(ctx.writer_conn, :note, note, tab: "sharing")
      render_async(view)

      assert [
               {"kept", _saved},
               {"share_narrow", narrow},
               {"share_undone", undone},
               {"share_approved", approved},
               {"share_undone", _undone_too},
               {"share_taken_back", taken_back}
             ] = history(view)

      assert narrow =~ ~s(Kept narrow by #{admin}: "Too narrow a case")
      for line <- [narrow, undone, approved, taken_back], do: assert(line =~ ~r/today \d\d:\d\d/)
      assert undone =~ "Undone by #{admin}. It asks again."
      assert approved =~ "Shared with everyone on this site"
      assert approved =~ ~s(Approved by #{admin}: "Now it is general")
      assert taken_back =~ "Taken back by #{writer}"
      refute has_element?(view, "[data-testid=knowledge-note-share-undo]")
    end

    test "every line of a request says who asked and why, to whoever asked and who decides",
         ctx do
      note = note!(ctx, title: "Mine", text: "Mine.", scope: :personal, actor: ctx.writer)

      ask = fn why ->
        MishkaAutomation.KnowledgeShareRequest
        |> Ash.Changeset.for_create(:ask, %{note_id: note.id, to_scope: :site, why: why},
          actor: ctx.writer,
          tenant: ctx.site.id
        )
        |> Ash.create!()
      end

      {:ok, _narrow} =
        "The desk asks daily"
        |> ask.()
        |> decide_share("rejected", ctx.site_admin, note: "Not yet")

      {:ok, _back} =
        MishkaAutomation.Scope.update(ask.("Asked too early"), :take_back, %{}, ctx.writer)

      ask.("It is ready now.")
      writer = MishkaAutomation.People.display(ctx.writer)

      {:ok, view, _html} = open_knowledge(ctx.writer_conn, :note, note, tab: "sharing")
      render_async(view)

      assert [
               {"kept", _saved},
               {"share_narrow", narrow},
               {"share_taken_back", back},
               {"share_open", open}
             ] = history(view)

      assert narrow =~ ~s(Asked by #{writer}: "The desk asks daily". Kept narrow by)
      assert back =~ ~s(Asked by #{writer}: "Asked too early". Taken back by #{writer})
      assert open =~ ~r/since today \d\d:\d\d/
      assert open =~ ~s(Asked by #{writer}: "It is ready now." Whoever may share notes)

      request = share_request(note)
      {:ok, _shared} = decide_share(request, "approved", ctx.site_admin, note: "Yes")
      other = log_in(build_conn_for_host(), reader(ctx.site, permissions: @writer))
      {:ok, view, _html} = open_knowledge(other, :note, note, tab: "sharing")
      render_async(view)
      assert {"share_approved", shared} = List.last(history(view))
      assert shared =~ "Approved by"
      refute render(view) =~ "It is ready now"
    end

    test "\"Only me\" says who did it, and each move is a line of its own", ctx do
      note = note!(ctx, title: "Mine", text: "Mine.", scope: :personal, actor: ctx.writer)
      writer = MishkaAutomation.People.display(ctx.writer)
      other = memory!(ctx.site, kind: :shared, name: "Team notes", actor: ctx.site_admin)
      {:ok, _kept} = MishkaAutomation.Scope.update(note, :keep_mine, %{}, ctx.writer)

      {:ok, view, _html} = open_knowledge(ctx.writer_conn, :note, note, tab: "sharing")
      render_async(view)
      assert [{"kept", _saved}, {"mine", mine}] = history(view)
      assert mine =~ "Kept for its owner alone"
      assert mine =~ "“Only me” by #{writer}"

      {:ok, site_memory} = MishkaAutomation.Knowledge.site_memory(ctx.site.id)
      shared = note!(ctx, title: "Shared", text: "Shared.", scope: :site)

      {:ok, _moved} =
        MishkaAutomation.Scope.update(
          shared,
          :move,
          %{memory_id: other.id, why: "The team's"},
          ctx.site_admin
        )

      {:ok, view, _html} = open_knowledge(ctx.writer_conn, :note, shared, tab: "sharing")
      render_async(view)
      assert {"moved", moved} = List.last(history(view))
      assert moved =~ "Moved from #{site_memory.name} to Team notes"
      assert moved =~ ~s(By #{MishkaAutomation.People.display(ctx.site_admin)}: "The team's")
    end

    test "a yes that moves a note writes the move too, and names no notebook of somebody else's",
         ctx do
      {:ok, site_memory} = MishkaAutomation.Knowledge.site_memory(ctx.site.id)

      own =
        MishkaAutomation.Test.Knowledge.note!(nil, title: "Own", text: "Own.", actor: ctx.writer)

      {:ok, _asked} =
        MishkaAutomation.Scope.update(
          own,
          :move,
          %{memory_id: site_memory.id, why: "All read it"},
          ctx.writer
        )

      {:ok, _shared} =
        own |> share_request() |> decide_share("approved", ctx.site_admin, note: "Useful")

      admin = MishkaAutomation.People.display(ctx.site_admin)

      for {conn, left} <- [{ctx.writer_conn, "Moved from "}, {ctx.site_admin_conn, "Moved to "}] do
        {:ok, view, _html} = open_knowledge(conn, :note, own, tab: "sharing")
        render_async(view)

        assert [{"kept", _saved}, {"moved", moved}, {"share_approved", _yes}] = history(view)
        assert moved =~ left
        assert moved =~ site_memory.name
        assert moved =~ "By #{admin}"
      end
    end

    test "a master in an undone answer is \"A master\" to the site, and an outsider reads no history",
         ctx do
      note = asked!(ctx, "By a master")
      {:ok, kept} = note |> share_request() |> decide_share("rejected", ctx.master, note: "Later")
      {:ok, _open} = MishkaAutomation.Scope.update(kept, :undo, %{}, ctx.master)

      {:ok, view, _html} = open_knowledge(ctx.writer_conn, :note, note, tab: "sharing")
      render_async(view)

      assert [{"kept", _kept}, {"share_open", _open}, {"share_narrow", narrow}, {_undone, undone}] =
               history(view)

      assert narrow =~ ~s(Kept narrow by A master: "Later")
      assert undone =~ "Undone by A master"

      other = log_in(build_conn_for_host(), reader(ctx.site, permissions: @writer))
      {:ok, view, _html} = open_knowledge(other, :note, note, tab: "sharing")
      refute render(view) =~ "Later"
    end

    test "a note already shared with the whole site offers no Ask to share it wider", ctx do
      note = note!(ctx, title: "Everyone's", text: "Shared already.", scope: :site)

      for conn <- [ctx.master_conn, ctx.site_admin_conn] do
        {:ok, view, _html} = open_knowledge(conn, :note, note, tab: "sharing")
        render_async(view)
        assert has_element?(view, "[data-testid=knowledge-note-sharing]")
        refute has_element?(view, "[data-testid=knowledge-note-head-share]")
        refute has_element?(view, "[data-testid=knowledge-note-share-ask]")
      end
    end

    test "a held note says who kept it and that no search finds it, with Approve for a decider",
         ctx do
      memory =
        MishkaAutomation.update_knowledge_memory!(ctx.memory, %{bot_notes_wait: true},
          actor: ctx.master
        )

      hub = [context: %{shared: %{hub: %{client_id: Ash.UUID.generate()}}}]

      {:ok, note} =
        KnowledgeNote
        |> Ash.Changeset.for_create(
          :add,
          %{memory_id: memory.id, title: "From a bot", text: "A bot learned this.", scope: :site},
          [actor: ctx.site_admin, tenant: ctx.site.id] ++ hub
        )
        |> Ash.create()

      {:ok, view, _html} = open_knowledge(ctx.master_conn, :note, note)
      banner = view |> element("[data-testid=knowledge-note-banner]") |> render() |> unmarked()
      assert banner =~ "Kept by an agent as"
      assert banner =~ "No search finds it yet"
      refute banner =~ "can read it"

      assert has_element?(
               view,
               "[data-testid=knowledge-note-facts]",
               "Kept by an agent over the MCP hub"
             )

      view |> element("[data-testid=knowledge-note-banner-approve]") |> render_click()

      view
      |> form("#knowledge-share-approve-window form")
      |> render_submit(%{"form" => %{"to_scope" => "site", "again" => "never", "why" => ""}})

      assert %{state: :fresh} = reload(note)
      # the page hears the save, then tells itself to read the note again: one message each
      render(view)
      refute has_element?(view, "[data-testid=knowledge-note-banner]")

      {:ok, writer_view, _html} = open_knowledge(ctx.writer_conn, :note, note)
      refute has_element?(writer_view, "[data-testid=knowledge-note-banner-approve]")
    end
  end

  describe "a held note nobody is asked about" do
    # A person's own, held: nobody but its owner decides about it.
    defp own!(ctx, person) do
      note =
        KnowledgeNote
        |> Ash.Changeset.for_create(
          :add,
          %{title: "Desk line", text: "Call the desk.", scope: :personal, hold: "It waits."},
          actor: person,
          tenant: ctx.site.id
        )
        |> Ash.create!()

      nil = share_request(note)
      note
    end

    test "offers its owner Only me, as a master, a site admin and a writer", ctx do
      for {conn, person} <- [
            {ctx.master_conn, MishkaCmsCore.Accounts.AdminSite.acting(ctx.master, ctx.site.id)},
            {ctx.site_admin_conn, ctx.site_admin},
            {ctx.writer_conn, ctx.writer}
          ] do
        note = own!(ctx, person)
        {:ok, view, _html} = open_knowledge(conn, :note, note)
        banner = view |> element("[data-testid=knowledge-note-banner]") |> render() |> unmarked()
        assert banner =~ "nobody is asked about it"
        assert banner =~ "Ask to share it wider"
        refute banner =~ "Open the requests"

        view |> element("[data-testid=knowledge-note-banner-only-me]") |> render_click()

        assert toast?(view, "It is kept for you alone.")
        assert %{state: :fresh, held_reason: nil} = reload(note)
        render(view)
        refute has_element?(view, "[data-testid=knowledge-note-banner]")
      end
    end

    test "opens Ask to share it wider from its banner", ctx do
      note = own!(ctx, ctx.writer)
      {:ok, view, _html} = open_knowledge(ctx.writer_conn, :note, note)
      view |> element("[data-testid=knowledge-note-banner] button", "wider") |> render_click()
      assert has_element?(view, "#knowledge-share-ask-window form")
    end

    test "gives a decider who is not its owner no Only me", ctx do
      {:ok, note} =
        KnowledgeNote
        |> Ash.Changeset.for_create(
          :add,
          %{title: "Desk line", text: "Call.", memory_id: ctx.memory.id, hold: "It waits."},
          actor: ctx.site_admin,
          tenant: ctx.site.id
        )
        |> Ash.create()

      {:ok, view, _html} = open_knowledge(ctx.master_conn, :note, note)
      assert has_element?(view, "[data-testid=knowledge-note-banner-approve]")
      refute has_element?(view, "[data-testid=knowledge-note-banner-only-me]")
    end
  end

  describe "an agent's note in a personal notebook" do
    setup ctx do
      {:ok, notebook} = MishkaAutomation.Knowledge.notebook(ctx.writer)
      hub = [context: %{shared: %{hub: %{client_id: Ash.UUID.generate()}}}]

      {:ok, note} =
        KnowledgeNote
        |> Ash.Changeset.for_create(
          :add,
          %{memory_id: notebook.id, title: "From the hub", text: "An agent saved this."},
          [actor: ctx.writer, tenant: ctx.site.id] ++ hub
        )
        |> Ash.create()

      %{note: note, request: share_request(note)}
    end

    test "opens no card and no request to anybody, and its page asks its owner", ctx do
      assert ctx.request == nil

      {:ok, decisions, _html} =
        live(ctx.master_conn, Decisions.address(%{"tab" => "waiting"}))

      render_async(decisions)
      refute has_element?(decisions, "[data-testid=deck-card]")

      for conn <- [ctx.master_conn, ctx.site_admin_conn] do
        {:ok, view, _html} = open_knowledge(conn)
        refute has_element?(view, "[data-testid=knowledge-share-row]")
      end

      {:ok, view, _html} = open_knowledge(ctx.writer_conn, :note, ctx.note)
      view |> element("[data-testid=knowledge-note-banner-only-me]") |> render_click()
      assert %{state: :fresh, scope: :personal} = reload(ctx.note)
    end
  end

  test "a note an Agent step kept names its workflow and opens the run", ctx do
    opts = [actor: ctx.master, tenant: ctx.site.id]
    workflow = published_workflow!(%{project_id: ctx.project.id, draft: @draft}, opts)
    run = start_run!(%{workflow_id: workflow.id}, opts)
    shared = %{hub: %{client_id: Ash.UUID.generate()}, automation_origin: %{run_id: run.id}}

    note =
      KnowledgeNote
      |> Ash.Changeset.for_create(
        :add,
        %{memory_id: ctx.memory.id, title: "From a run", text: "Learned.", scope: :site},
        opts ++ [context: %{shared: shared}]
      )
      |> Ash.create!()

    assert note.added_through == :agent
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    # Who may read Knowledge alone is not told the name of a workflow, nor led to a run.
    for {conn, who, opens?} <- [
          {ctx.master_conn, "an agent in a run of Answers, as", true},
          {log_in(build_conn_for_host(), admin), "an agent in a run of Answers, as", true},
          {ctx.site_admin_conn, "an agent in a workflow's run, as", false}
        ] do
      {:ok, view, _html} = open_knowledge(conn, :note, note)

      assert has_element?(
               view,
               "[data-testid=knowledge-note-facts]",
               "Kept by an agent in a workflow's run"
             )

      refute render(view) =~ "over the MCP hub"

      assert has_element?(view, "[data-testid=knowledge-note-facts]", words(who))

      assert opens? ==
               has_element?(
                 view,
                 "[data-testid=knowledge-note-facts] a[href$='/runs/#{run.id}']",
                 words(who)
               )
    end
  end

  test "a run's What it read opens the notes that run read, and the chip clears it", ctx do
    first = note!(ctx, title: "Refund window", text: "Refunds take fourteen days.")
    second = note!(ctx, title: "Refund owner", text: "Refunds go to the billing team.")
    _other = note!(ctx, title: "Tone", text: "Short sentences.")
    index!(ctx.site)

    opts = [actor: ctx.master, tenant: ctx.site.id]
    workflow = published_workflow!(%{project_id: ctx.project.id, draft: @draft}, opts)
    run = start_run!(%{workflow_id: workflow.id}, opts)
    {:ok, reader} = Reader.for_run(run, "one", ctx.master)
    result = MishkaAutomation.Test.Knowledge.search(reader, "refunds", [])
    assert length(result.hits) >= 2

    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn, :knowledge, nil, run: run.id)
    assert Enum.sort(titles(view)) == Enum.sort([first.title, second.title])
    assert has_element?(view, "[data-testid=knowledge-filter-clear]", "What one run read")

    view |> element("[data-testid=knowledge-filter-clear]") |> render_click()
    render_async(view)
    assert "Tone" in titles(view)
  end
end
