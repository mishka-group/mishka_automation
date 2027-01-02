# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.KnowledgeNotePageTest do
  @moduledoc """
  The page of one note (#234): its head by state, its tabs, Edit, Mark it old with Undo, Archive
  and Bring it back, Move, who can find it, for a master and a site admin; another site's note
  and a wrong id are "not here".
  """

  use MishkaAutomation.Test.KnowledgePageCase

  require Ash.Query

  import MishkaAutomation.Test.Knowledge,
    only: [
      index!: 1,
      embed!: 1,
      stub_embedder: 2,
      search: 3,
      assert_found: 2,
      refute_found: 2
    ]

  alias MishkaAutomation.Knowledge.Reader
  alias MishkaAutomation.Test.Leaving
  alias MishkaAutomationWeb.Knowledge.NoteTabs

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

  defp heads(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid^=knowledge-note-head-]")
    |> Enum.map(
      &(&1
        |> LazyHTML.attribute("data-testid")
        |> hd()
        |> String.replace_prefix("knowledge-note-head-", ""))
    )
  end

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" ")))
  end

  defp toast?(view, text),
    do:
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> unmarked()
      |> String.contains?(text)

  defp reload(note) do
    MishkaAutomation.KnowledgeNote
    |> Ash.Query.for_read(:with_archived, %{id: note.id}, tenant: note.site_id, authorize?: false)
    |> Ash.read_one!()
  end

  defp read_in_run(ctx, question) do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)
    opts = [actor: admin, tenant: ctx.site.id]
    project = create_project!(%{name: "Content"}, opts)
    workflow = published_workflow!(%{project_id: project.id, draft: @draft}, opts)
    run = start_run!(%{workflow_id: workflow.id}, opts)
    {:ok, reader} = Reader.for_run(run, "one", admin)
    {search(reader, question, []), run}
  end

  test "a master and a site admin open a note with its pill, chips, buttons, numbers and tabs",
       ctx do
    note =
      note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.", tags: ["refunds"])

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn, :note, note)

      assert texts(view, "[data-testid=knowledge-note-state]") == ["Fresh"]
      assert heads(view) == ["edit", "old", "move", "archive"]
      assert has_element?(view, "[data-testid=knowledge-note-number-read_in]", "0 runs")
      assert has_element?(view, "[data-testid=record-tabs-versions-count]", "1")
      assert has_element?(view, "[data-testid=knowledge-note-facts]", "refunds")
      refute has_element?(view, "[data-testid=knowledge-note-banner]")
    end
  end

  test "an archived note keeps the runs that read it this month", ctx do
    note = note!(ctx, title: "Winter prices", text: "Ten off every plan in winter.")
    index!(ctx.site)
    {_result, _run} = read_in_run(ctx, "winter prices")
    :ok = Ash.destroy!(note, action: :archive, tenant: ctx.site.id, authorize?: false)

    {:ok, view, _html} = open_knowledge(ctx.master_conn, :note, note)
    assert has_element?(view, "[data-testid=knowledge-note-number-read_in]", "1 run")
    assert has_element?(view, "[data-testid=record-tabs-runs-count]", "1")
  end

  test "what the cleaners left out stands under the text with its reason, and Keep this one brings it back",
       ctx do
    left_out = [
      %{"text" => "Share", "why" => "Words of the page's frame", "by" => "frame_words", "at" => 1}
    ]

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      note =
        note!(ctx, title: "Mugs", text: "# Mugs\n\nA blue mug.")
        |> Ash.Changeset.for_update(:edit, %{},
          tenant: ctx.site.id,
          authorize?: false,
          context: %{left_out: left_out}
        )
        |> Ash.update!()

      {:ok, view, _html} = open_knowledge(conn, :note, note)

      assert has_element?(
               view,
               "[data-testid=knowledge-note-left-out] summary",
               "1 × Words of the page's frame"
             )

      view |> element("[data-testid=knowledge-note-keep-this]") |> render_click()

      assert toast?(view, "It is back in the text.")
      assert %{version_number: 3} = reload(note)
      assert texts(view, "[data-testid=knowledge-note-kept]") == ["# Mugs Share A blue mug."]
      refute has_element?(view, "[data-testid=knowledge-note-keep-this]")
    end
  end

  test "What was kept shows the summary, else the note's own text", ctx do
    plain =
      note!(ctx, title: "Support hours", text: "Support answers from nine to six.", summary: nil)

    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn, :note, plain)

    assert texts(view, "[data-testid=knowledge-note-kept]") == [
             "Support answers from nine to six."
           ]

    summed =
      note!(ctx,
        title: "Refunds",
        text: "A refund takes fourteen days.",
        summary: "Fourteen days."
      )

    {:ok, view, _html} = open_knowledge(ctx.master_conn, :note, summed)
    assert texts(view, "[data-testid=knowledge-note-kept]") == ["Fourteen days."]
    assert texts(view, "[data-testid=knowledge-note-rest]") == ["A refund takes fourteen days."]
  end

  test "What was kept shows under the summary what the text says beside it, once", ctx do
    summary = "The price list is published on Monday."

    for {text, rest} <- [
          {summary <> "\n\n- Oscar: tell the shops", ["- Oscar: tell the shops"]},
          {summary, []}
        ] do
      note = note!(ctx, title: "Price list", text: text, summary: summary)
      {:ok, view, _html} = open_knowledge(ctx.site_admin_conn, :note, note)
      assert texts(view, "[data-testid=knowledge-note-kept]") == [summary]
      assert texts(view, "[data-testid=knowledge-note-rest]") == rest
    end
  end

  test "a list inside a list keeps the spaces its lines start with, and long lines wrap", ctx do
    summary = "Who tells whom."
    rest = "  - Oscar\n    - the shops\n- Mona"
    note = note!(ctx, title: "Telling", text: summary <> "\n\n" <> rest, summary: summary)
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn, :note, note)

    shown =
      view
      |> element("[data-testid=knowledge-note-rest]")
      |> render()
      |> LazyHTML.from_fragment()

    assert unmarked(LazyHTML.text(shown)) == rest
    assert [classes] = LazyHTML.attribute(shown, "class")
    assert classes =~ "whitespace-pre-wrap [overflow-wrap:anywhere]"
  end

  defp piece_states(view),
    do:
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=knowledge-note-piece]")
      |> Enum.map(&(&1 |> LazyHTML.attribute("data-state") |> hd()))

  test "its pieces are full text while the site embeds nothing, and Settings is one press away",
       ctx do
    note = note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
    index!(ctx.site)

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn, :note, note)
      render_async(view)

      assert piece_states(view) == ["words"]
      assert has_element?(view, "[data-testid=knowledge-note-pieces-model]", "none is set")
      assert has_element?(view, "[data-testid=knowledge-note-number-pieces]", "full text only")

      assert view
             |> element("[data-testid=knowledge-note-pieces-settings]")
             |> render() =~ "section=knowledge"
    end
  end

  test "a piece turns from embedding to done as its batch is embedded, while the page is open",
       ctx do
    note = note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
    index!(ctx.site)
    stub_embedder(ctx.site, [["refund", "money back"]])

    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn, :note, note)
    render_async(view)

    assert piece_states(view) == ["waiting"]
    assert has_element?(view, "[data-testid=knowledge-note-pieces-model]", "concepts")
    assert has_element?(view, "[data-testid=knowledge-note-number-pieces]", "1 waits")

    topic = "automation:knowledge_space:#{ctx.site.id}:changed"
    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)
    embed!(ctx.site)
    assert_receive %Phoenix.Socket.Broadcast{topic: ^topic}

    settled(view)

    assert piece_states(view) == ["embedded"]
    assert has_element?(view, "[data-testid=knowledge-note-number-pieces]", "all embedded")
  end

  test "a note card on Knowledge opens the note's page by its id", ctx do
    note = note!(ctx, title: "Refund policy")
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)

    {:ok, page, _html} =
      view
      |> element("a[data-testid=knowledge-note][href*='#{note.id}']")
      |> render_click()
      |> follow_redirect(ctx.site_admin_conn)

    assert has_element?(page, "[data-testid=knowledge-note-state]")
  end

  test "a wrong id, a missing note and another site's note are not here", ctx do
    other = create_site!()
    :ok = MishkaCmsCore.Install.Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(other.id)
    {:ok, theirs} = MishkaAutomation.Knowledge.site_memory(other.id)
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    elsewhere = note!(%{ctx | site: other, site_admin: admin}, title: "Theirs", memory: theirs)

    for id <- ["not-an-id", Ecto.UUID.generate(), elsewhere.id] do
      {:ok, view, _html} = open_knowledge(ctx.site_admin_conn, :note, id)
      assert has_element?(view, "[data-testid=knowledge-note-not-here]")
    end
  end

  test "a master on All sites opens the note, which says whose it is", ctx do
    note = note!(ctx, title: "Refund policy")
    :ok = MishkaCmsCore.Accounts.AdminSite.keep(ctx.master, "all")
    {:ok, view, _html} = open_knowledge(ctx.master_conn, :note, note)
    assert has_element?(view, "[data-testid=automation-knowledge-note-page]", "Refund policy")
    assert has_element?(view, "[data-role=site-label]", ctx.site.name)

    {:ok, view, _html} = open_knowledge(ctx.master_conn, :note, %{note | id: Ash.UUID.generate()})
    assert has_element?(view, "[data-testid=knowledge-note-not-here]")
  end

  test "Back to another tab asks over a typed edit", ctx do
    note = note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn, :note, note, tab: "versions")
    view |> element("[data-testid=knowledge-note-head-edit]") |> render_click()
    form = "#knowledge-note-edit-window form"
    view |> form(form) |> render_change(%{"form" => %{"title" => "Refunds"}})

    Leaving.assert_window_held(
      view,
      "/admin/dashboard/automation/knowledge/notes/#{note.id}",
      form <> " input[value=Refunds]",
      patch: true
    )
  end

  test "Edit validates its fields, keeps a new version and marks the old one old", ctx do
    note = note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn, :note, note, tab: "versions")

    view |> element("[data-testid=knowledge-note-head-edit]") |> render_click()
    form = "#knowledge-note-edit-window form"

    view
    |> form(form)
    |> render_submit(%{"form" => %{"title" => "Refunds", "summary" => "", "what_changed" => ""}})

    assert reload(note).version_number == 1

    view
    |> form(form)
    |> render_submit(%{
      "form" => %{
        "title" => "Refunds",
        "summary" => "A refund takes ten days.",
        "tag_line" => "a, b, c, d, e, f, g",
        "what_changed" => "Shorter"
      }
    })

    assert reload(note).version_number == 1
    assert render(view) =~ "At most 6 tags."

    view
    |> form(form)
    |> render_submit(%{
      "form" => %{
        "title" => "Refunds",
        "summary" => "A refund takes ten days.",
        "tag_line" => "refunds",
        "what_changed" => "Shorter"
      }
    })

    assert toast?(view, "Saved as version 2.")
    refute toast?(view, "cut again"), "the form keeps the text, so nothing says it is cut again"
    render_async(view)
    assert texts(view, "[data-testid=knowledge-note-version]") |> length() == 2
    assert [first | _rest] = texts(view, "[data-testid=knowledge-note-version]")
    assert first =~ "v2" and first =~ "Shorter" and first =~ "The one search returns"
    assert first =~ "Text unchanged"
    assert List.last(texts(view, "[data-testid=knowledge-note-version]")) =~ "Marked old"
    refute List.last(texts(view, "[data-testid=knowledge-note-version]")) =~ "Text unchanged"
  end

  test "Edit corrects the text: a new version with the new text, cut again", ctx do
    note = note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn, :note, note, tab: "versions")

    view |> element("[data-testid=knowledge-note-head-edit]") |> render_click()
    form = "#knowledge-note-edit-window form"

    assert view |> element("#{form} textarea[name='form[text]']") |> render() =~
             "A refund takes fourteen days."

    view
    |> form(form)
    |> render_submit(%{
      "form" => %{"summary" => "Refunds.", "text" => "", "what_changed" => "Emptied"}
    })

    assert reload(note).version_number == 1

    view
    |> form(form)
    |> render_submit(%{
      "form" => %{
        "summary" => "Refunds.",
        "text" => "A refund takes\r\nten days.",
        "what_changed" => "Ten days now"
      }
    })

    assert toast?(view, "Saved as version 2. Its pieces are being cut again.")

    assert %{text: "A refund takes\nten days."} =
             MishkaAutomation.KnowledgeNoteVersion
             |> Ash.Query.filter(note_id == ^note.id and number == 2)
             |> Ash.read_one!(tenant: note.site_id, authorize?: false)

    render_async(view)
    assert [first, _old] = texts(view, "[data-testid=knowledge-note-version]")
    assert first =~ "Ten days now"
    refute first =~ "Text unchanged"
  end

  test "Edit in a tab that opened before another tab's edit is refused, its words kept", ctx do
    note = note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
    {:ok, stale, _html} = open_knowledge(ctx.site_admin_conn, :note, note)
    {:ok, fresh, _html} = open_knowledge(ctx.site_admin_conn, :note, note)
    form = "#knowledge-note-edit-window form"

    for view <- [stale, fresh],
        do: view |> element("[data-testid=knowledge-note-head-edit]") |> render_click()

    fresh
    |> form(form)
    |> render_submit(%{
      "form" => %{"title" => "Refunds", "summary" => "Ten days.", "what_changed" => "First"}
    })

    assert toast?(fresh, "Saved as version 2.")

    stale
    |> form(form)
    |> render_submit(%{
      "form" => %{"title" => "Old tab", "summary" => "Five days.", "what_changed" => "Second"}
    })

    assert toast?(stale, "This note changed since you opened it. Reload to see version 2.")
    refute toast?(stale, "Saved as version")
    assert %{version_number: 2, title: "Refunds"} = reload(note)

    assert stale |> element("#{form} input[name='form[title]']") |> render() =~ "Old tab"
    assert stale |> element("#{form} textarea[name='form[summary]']") |> render() =~ "Five days."
  end

  test "an edit names the version it opened on; a stale one is refused in the database too",
       ctx do
    note = note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")

    edit = fn record, opened ->
      record
      |> Ash.Changeset.for_update(
        :edit,
        %{title: "Again", what_changed: "Again", opened_version: opened},
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )
      |> Ash.update()
    end

    assert {:error, %Ash.Error.Invalid{} = error} = edit.(note, 0)
    assert error |> Exception.message() |> unmarked() =~ "Reload to see version 1."
    assert {:ok, %{version_number: 2}} = edit.(note, 1)

    assert {:error, _stale} = edit.(note, 1),
           "the record read before the other edit still says 1, so the update's filter refuses it"

    assert reload(note).version_number == 2
  end

  test "Mark it old asks, takes the note out of search, and Undo brings it back", ctx do
    note = note!(ctx, title: "Winter prices", text: "Ten off every plan in winter.")
    index!(ctx.site)
    {_result, run} = read_in_run(ctx, "winter prices")

    {:ok, view, _html} = open_knowledge(ctx.master_conn, :note, note, tab: "runs")
    render_async(view)

    assert view
           |> element("[data-testid=knowledge-note-read][data-outcome=read]")
           |> render()
           |> unmarked() =~
             "run #{MishkaAutomationWeb.Run.Words.number(run)}"

    view |> element("[data-testid=knowledge-note-head-old]") |> render_click()
    assert render(view) =~ "Mark this note old?"
    render_submit(view, "question_confirm", %{"reason" => ""})

    assert reload(note).state == :old
    assert toast?(view, "The note is marked old.")
    assert texts(view, "[data-testid=knowledge-note-state]") == ["Marked old"]
    assert has_element?(view, "[data-testid=knowledge-note-banner][data-state=old]")
    assert has_element?(view, "[data-testid=knowledge-note-number-found]", "0 times")
    ctx.site_admin |> search("winter prices", site_id: ctx.site.id) |> refute_found(note)
    render_async(view)
    assert has_element?(view, "[data-testid=knowledge-note-read]")

    view |> element("[data-role=gervaz-toast-undo]") |> render_click()
    # The Undo arrives as a message the page sends itself; rendering waits for it.
    assert toast?(view, "It is fresh again. Search returns it.")
    assert reload(note).state == :fresh
    index!(ctx.site)
    ctx.site_admin |> search("winter prices", site_id: ctx.site.id) |> assert_found(note)
  end

  test "Archive needs a reason, and Bring it back returns the note", ctx do
    note = note!(ctx, title: "Old rule", text: "Comments wait a day.")
    {:ok, view, _html} = open_knowledge(ctx.master_conn, :note, note)

    view |> element("[data-testid=knowledge-note-head-archive]") |> render_click()
    assert render(view) =~ "Archive this note?"
    render_submit(view, "question_confirm", %{"reason" => ""})
    refute reload(note).state == :archived

    render_submit(view, "question_confirm", %{"reason" => "It was saved by mistake"})
    assert reload(note).state == :archived
    assert toast?(view, "The note was archived.")
    assert heads(view) == ["back"]

    view |> element("[data-testid=knowledge-note-head-back]") |> render_click()
    assert reload(note).state == :fresh
    assert toast?(view, "The note is back.")
  end

  test "Archive on a note another tab archived while it asked says so and keeps why", ctx do
    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      note = note!(ctx, title: "Old rule", text: "Comments wait a day.")
      {:ok, view, _html} = open_knowledge(conn, :note, note)
      view |> element("[data-testid=knowledge-note-head-archive]") |> render_click()

      note
      |> Ash.Changeset.for_destroy(:archive, %{why: "First"},
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )
      |> Ash.destroy!()

      render_submit(view, "question_confirm", %{"reason" => "Again"})

      assert toast?(view, "It was changed somewhere else before this. Nothing was done.")
      refute has_element?(view, "[data-role=gervaz-toast-undo]")
      assert List.last(reload(note).history)["why"] == "First"
      assert heads(view) == ["back"]
    end
  end

  test "Move keeps a note where it is, or moves it to a narrower memory", ctx do
    note = note!(ctx, title: "Tone", text: "Short sentences.")
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn, :note, note)

    view |> element("[data-testid=knowledge-note-head-move]") |> render_click()
    form = "#knowledge-note-move-window form"

    view
    |> form(form)
    |> render_submit(%{"form" => %{"memory_id" => ctx.memory.id, "why" => "Stay"}})

    assert toast?(view, ~s(It stays in "#{ctx.memory.name}".))

    # They keep no notebook yet: the card goes by their own id, and the move makes it.
    view |> element("[data-testid=knowledge-note-head-move]") |> render_click()
    assert has_element?(view, form, "My notebook")

    view
    |> form(form, %{"form" => %{"memory_id" => ctx.site_admin.id, "why" => "Only mine"}})
    |> render_submit()

    {:ok, notebook} = MishkaAutomation.Knowledge.notebook(ctx.site_admin, ctx.site.id)
    assert %{memory_id: memory_id, scope: :personal, owner_id: owner_id} = reload(note)
    assert {memory_id, owner_id} == {notebook.id, ctx.site_admin.id}
    assert toast?(view, "Moved to")
  end

  test "Who can find it answers from the search's own filter for each scope", ctx do
    note = note!(ctx, title: "Site rule", text: "Every page has a title.")
    index!(ctx.site)
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn, :note, note, tab: "sharing")

    answers =
      view
      |> settled()
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=knowledge-note-who]")
      |> Enum.map(
        &{hd(LazyHTML.attribute(&1, "data-key")), hd(LazyHTML.attribute(&1, "data-answer"))}
      )

    assert answers == [
             {"own", "yes"},
             {"project", "yes"},
             {"other_project", "yes"},
             {"outsider", "yes"},
             {"other_site", "never"}
           ]

    assert has_element?(view, "[data-testid=knowledge-note-history]", "Kept")
  end

  test "a personal note is found by its owner alone" do
    rows =
      NoteTabs.who_rows(%{scope: :personal, added_by_text: "ana@example.com"},
        own: :yes,
        project: :no
      )

    assert [%{who: who, tone: :ok}, %{tone: :no}] = rows
    assert unmarked(who) == "ana@example.com, in their own searches"
  end

  test "the usual place reads as the board says" do
    assert Enum.map([nil, 1, 2, 3, 7], &(&1 |> NoteTabs.place() |> unmarked())) == [
             "n/a",
             "1st",
             "2nd",
             "3rd",
             "7th"
           ]
  end
end
