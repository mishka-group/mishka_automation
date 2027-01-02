# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.KnowledgePageTest do
  use MishkaAutomation.Test.KnowledgePageCase

  require Ash.Query

  alias MishkaAutomation.{Events, KnowledgeMemory, KnowledgeNote}
  alias MishkaAutomation.Test.Knowledge, as: Kit
  alias MishkaAutomation.Test.Leaving

  alias Phoenix.LiveView.AsyncResult

  defmodule BrokenGate do
    @moduledoc false
    def call(_data), do: raise("broken gate")
  end

  defmodule BrokenHelp do
    @moduledoc false
    def optional?, do: true
    def call(_data), do: raise("broken help")
  end

  defp text(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" ")))
  end

  defp titles(view), do: text(view, "[data-testid=knowledge-note-title]")

  test "a master and a site admin see the page with its sections and numbers", ctx do
    note!(ctx, title: "Refund policy", text: "A refund takes 14 days.")

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn)

      for key <- ~w(numbers memories find scopes trail notes reads) do
        assert has_element?(view, "[data-testid='knowledge-section-automation.knowledge.#{key}']")
      end

      assert [_value] = text(view, "[data-testid=knowledge-number-notes] .mk-tick")
      assert text(view, "[data-testid=knowledge-number-notes] .mk-tick") == ["1"]
      assert text(view, "[data-testid=knowledge-number-pieces]") |> hd() =~ "full text only"
      assert titles(view) == ["Refund policy"]

      assert text(view, "[data-testid=knowledge-notes-count]") == [
               "Showing 1 of 1 · newest first"
             ]

      assert has_element?(view, "[data-testid=knowledge-memory]", "Site memory")
    end
  end

  test "a master on All sites is asked to pick a site", ctx do
    :ok = MishkaCmsCore.Accounts.AdminSite.keep(ctx.master, "all")
    conn = log_in(build_conn_for_host(), ctx.master)
    {:ok, view, _html} = live(conn, "/admin/dashboard/automation/knowledge")
    assert has_element?(view, "[data-testid=knowledge-pick-site]")
    refute has_element?(view, "[data-testid=knowledge-notes-section]")
  end

  test "the scope, the memory and the kind filters combine and clear", ctx do
    {:ok, other} =
      KnowledgeMemory
      |> Ash.Changeset.for_create(:create, %{name: "Release notes", kind: :shared},
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )
      |> Ash.create()

    note!(ctx, title: "Site article")
    note!(ctx, title: "Site chat", kind: :chat)
    note!(ctx, title: "Release article", memory: other)
    note!(ctx, title: "Mine alone", memory: nil, scope: :personal)

    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    assert length(titles(view)) == 4

    view |> element("[data-testid=knowledge-ring-personal]") |> render_click()
    render_async(view)
    assert_patched(view, "/admin/dashboard/automation/knowledge?scope=personal")
    assert titles(view) == ["Mine alone"]
    assert text(view, "[data-testid=knowledge-filter-clear]") == ["Yours alone only"]

    view |> element("[data-testid=knowledge-filter-clear]") |> render_click()
    render_async(view)
    assert length(titles(view)) == 4

    view
    |> element("[data-testid=knowledge-memory][data-id='#{other.id}']")
    |> render_click()

    render_async(view)
    assert titles(view) == ["Release article"]
    assert text(view, "[data-testid=knowledge-filter-clear]") == ["Release notes only"]

    view |> element("[data-testid=knowledge-memory][data-id='#{other.id}']") |> render_click()
    render_async(view)
    view |> element("[data-testid=knowledge-kinds-chat]") |> render_click()
    render_async(view)
    assert titles(view) == ["Site chat"]
    assert text(view, "[data-testid=knowledge-notes-count]") == ["Showing 1 of 1 that match"]

    view |> element("[data-testid=knowledge-kinds-all]") |> render_click()
    render_async(view)
    assert length(titles(view)) == 4
  end

  test "a memory card keeps the notes to it, lights up, lives in the address and clears", ctx do
    {:ok, other} =
      KnowledgeMemory
      |> Ash.Changeset.for_create(:create, %{name: "Blog check", kind: :shared},
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )
      |> Ash.create()

    note!(ctx, title: "Site article")
    note!(ctx, title: "Blog article", memory: other)
    card = "[data-testid=knowledge-memory][data-id='#{other.id}']"
    query = "/admin/dashboard/automation/knowledge?mem=#{other.id}"

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn)
      assert has_element?(view, card <> "[aria-pressed=false][aria-controls=notes]")

      assert [press] =
               view
               |> render()
               |> LazyHTML.from_fragment()
               |> LazyHTML.query(card)
               |> LazyHTML.attribute("phx-click")

      assert press =~ ~s("focus") and press =~ "#notes-heading"
      refute has_element?(view, "[data-testid=knowledge-memory-showing]")
      refute has_element?(view, "[data-testid=knowledge-notes-of]")

      view |> element(card) |> render_click()
      render_async(view)
      assert_patched(view, query)

      assert has_element?(view, card <> "[aria-pressed=true]")
      assert text(view, card <> " [data-testid=knowledge-memory-showing]") == ["Showing"]
      assert text(view, "[data-testid=knowledge-memory][aria-pressed=true]") |> length() == 1
      assert titles(view) == ["Blog article"]

      assert has_element?(view, "#notes-heading[data-testid=knowledge-notes-of][tabindex='-1']")

      assert text(view, "[data-testid=knowledge-notes-of]") == ["Notes in Blog check"]
      assert text(view, "[data-testid=knowledge-notes-count]") == ["Showing 1 of 1 that match"]

      view |> element("[data-testid=knowledge-notes-show-all]") |> render_click()
      render_async(view)
      assert_patched(view, "/admin/dashboard/automation/knowledge")
      assert has_element?(view, card <> "[aria-pressed=false]")
      refute has_element?(view, "[data-testid=knowledge-notes-of]")
      assert length(titles(view)) == 2

      view |> element(card) |> render_click()
      render_async(view)
      view |> element(card) |> render_click()
      render_async(view)
      assert_patched(view, "/admin/dashboard/automation/knowledge")
      assert has_element?(view, card <> "[aria-pressed=false]")
      assert length(titles(view)) == 2
    end
  end

  test "Clean what is here says what it leaves out, runs in the background and is undone", ctx do
    other = Kit.memory!(ctx.site, name: "Old pages")

    Kit.note!(other,
      actor: ctx.site_admin,
      title: "Mug",
      kind: :web_page,
      text: "# Mug\n\nSkip to content\n\nA mug holds 300 ml."
    )

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn, :knowledge, nil, mem: other.id)
      view |> element("[data-testid=knowledge-tidy-clean]") |> render_click()
      html = view |> render_async() |> unmarked()
      assert html =~ "Captured here: 1 note. To be cleaned: 1."
      assert html =~ "Left out: 1 × Words of the page&#39;s frame."
      assert html =~ "For example &quot;Skip to content&quot; in &quot;Mug&quot;."

      render_submit(view, "question_confirm", %{})
      assert unmarked(render(view)) =~ "It runs in the background."
      Kit.tidy_memories!()
      render_async(view)
      assert text(view, "[data-testid=knowledge-tidied]") == ["1 note cleaned"]

      view |> element("[data-testid=knowledge-tidy-undo]") |> render_click()
      Kit.tidy_memories!()
      render_async(view)
      assert text(view, "[data-testid=knowledge-tidied]") == ["1 note is as it was"]
      refute has_element?(view, "[data-testid=knowledge-tidy-undo]")
    end
  end

  test "an address with a memory opens with its card lit and its notes alone", ctx do
    {:ok, other} =
      KnowledgeMemory
      |> Ash.Changeset.for_create(:create, %{name: "Blog check", kind: :shared},
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )
      |> Ash.create()

    note!(ctx, title: "Site article")
    note!(ctx, title: "Blog article", memory: other)

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn, :knowledge, nil, mem: other.id)

      assert has_element?(
               view,
               "[data-testid=knowledge-memory][data-id='#{other.id}'][aria-pressed=true]"
             )

      assert titles(view) == ["Blog article"]
      assert text(view, "[data-testid=knowledge-notes-of]") == ["Notes in Blog check"]
    end
  end

  test "Show 4 more adds four cards, up to the count", ctx do
    for n <- 1..10, do: note!(ctx, title: "Note #{n}")
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)

    assert length(titles(view)) == 8
    assert text(view, "[data-testid=knowledge-notes-count]") == ["Showing 8 of 10 · newest first"]
    assert text(view, "[data-testid=knowledge-notes-more]") == ["Show 2 more"]

    view |> element("[data-testid=knowledge-notes-more]") |> render_click()
    render_async(view)
    assert length(titles(view)) == 10
    refute has_element?(view, "[data-testid=knowledge-notes-more]")
  end

  test "Add a memory refuses a name the site has, then adds the card", ctx do
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    view |> element("[data-testid=knowledge-add-memory]") |> render_click()

    html =
      view
      |> form("[id^=knowledge-memory-form] form")
      |> render_submit(%{"form" => %{"name" => "site memory", "kind" => "shared"}})

    assert html =~ "A memory with this name exists."

    view
    |> form("[id^=knowledge-memory-form] form")
    |> render_submit(%{"form" => %{"name" => "Release notes", "kind" => "shared"}})

    assert unmarked(render(view)) =~
             "The memory &quot;Release notes&quot; was added. It is empty."

    assert KnowledgeMemory
           |> Ash.Query.filter(name == "Release notes")
           |> Ash.exists?(tenant: ctx.site.id, authorize?: false)
  end

  test "Back asks over a typed memory and a typed note", ctx do
    for {button, form, field} <- [
          {"knowledge-add-memory", "[id^=knowledge-memory-form] form", "name"},
          {"knowledge-head-automation.knowledge.add_note", "[id^=knowledge-note-form] form",
           "title"}
        ] do
      {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
      view |> element("[data-testid='#{button}']") |> render_click()
      view |> form(form) |> render_change(%{"form" => %{field => "Refunds"}})

      Leaving.assert_window_held(
        view,
        "/admin/dashboard/automation",
        form <> " input[value=Refunds]"
      )
    end
  end

  test "Add a memory names the site's model for embeddings, set in Settings, and saves with it",
       ctx do
    model = fn view ->
      view
      |> render()
      |> unmarked()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[id^=knowledge-memory-form] select[name='form[model]'] option")
      |> Enum.map(&LazyHTML.text/1)
    end

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn)
      view |> element("[data-testid=knowledge-add-memory]") |> render_click()
      assert model.(view) == ["The one of the site: none yet, search is by words"]
    end

    Kit.stub_embedder(ctx.site, [["refund", "money back"]])
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    view |> element("[data-testid=knowledge-add-memory]") |> render_click()
    assert model.(view) == ["The one of the site: concepts"]

    view
    |> form("[id^=knowledge-memory-form] form")
    |> render_submit(%{"form" => %{"name" => "Refunds", "kind" => "shared", "model" => "site"}})

    assert KnowledgeMemory
           |> Ash.Query.filter(name == "Refunds")
           |> Ash.exists?(tenant: ctx.site.id, authorize?: false)
  end

  test "Add a note saves it, and Find by meaning finds it by its words after the index job",
       ctx do
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)

    view
    |> element("[data-testid='knowledge-head-automation.knowledge.add_note']")
    |> render_click()

    view
    |> form("[id^=knowledge-note-form] form")
    |> render_submit(%{
      "form" => %{
        "kind" => "article",
        "title" => "Refund policy",
        "text" => "A refund takes fourteen days from the day the order is cancelled.",
        "tag_line" => "refunds, orders",
        "memory_id" => ctx.memory.id
      }
    })

    assert unmarked(render(view)) =~ "&quot;Refund policy&quot; was saved."
    note = KnowledgeNote |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    assert note.tags == ["refunds", "orders"]

    Kit.index!(note)

    view |> element("[data-testid=knowledge-try]", "rules for comments") |> render_click()
    render_async(view)
    assert has_element?(view, "[data-testid=knowledge-find-empty]", "Nothing was found")

    view |> form("#knowledge-find-form") |> render_change(%{"q" => "refund fourteen days"})
    render_async(view)

    assert text(view, "[data-testid=knowledge-hit] .font-bold")
           |> Enum.any?(&(&1 =~ "Refund policy"))

    # Archived in another tab: the hit goes.
    note
    |> Ash.Changeset.for_destroy(:archive, %{why: "Old"},
      actor: ctx.site_admin,
      tenant: ctx.site.id
    )
    |> Ash.destroy!()

    render(view)
    refute has_element?(view, "[data-testid=knowledge-hit]", "Refund policy")
  end

  describe "Add a note of a writer with no notebook" do
    setup ctx do
      writer =
        Kit.reader(ctx.site,
          permissions: [
            "admin:dashboard:automation:knowledge",
            "admin:dashboard:automation:knowledge:write"
          ]
        )

      %{writer: writer, conn: log_in(build_conn_for_host(), writer)}
    end

    defp add_note(conn, title, memory_id) do
      {:ok, view, _html} = open_knowledge(conn)

      view
      |> element("[data-testid='knowledge-head-automation.knowledge.add_note']")
      |> render_click()

      values = %{
        "title" => title,
        "text" => "We open at nine.",
        "memory_id" => memory_id || value_of(view, "My notebook")
      }

      view |> form("[id^=knowledge-note-form] form", %{"form" => values}) |> render_change()

      assert has_element?(
               view,
               "[name='form[memory_id]'][value='#{values["memory_id"]}'][checked]"
             )

      view |> form("[id^=knowledge-note-form] form") |> render_submit()
      view
    end

    # The choice card's value whose words hold `name`: there is exactly one.
    defp value_of(view, name) do
      [card] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[id^=knowledge-note-form] label:has([name='form[memory_id]'])")
        |> Enum.filter(&(LazyHTML.text(&1) =~ name))

      [value] = card |> LazyHTML.query("[name='form[memory_id]']") |> LazyHTML.attribute("value")
      value
    end

    test "offers My notebook, and the first save makes it; the next note goes in the same one",
         ctx do
      view = add_note(ctx.conn, "Opening hours", nil)
      assert unmarked(render(view)) =~ "&quot;Opening hours&quot; was saved. Search finds it"

      add_note(ctx.conn, "Closing hours", nil)

      assert [one, two] = Ash.read!(KnowledgeNote, tenant: ctx.site.id, authorize?: false)
      assert one.memory_id == two.memory_id
      assert %{scope: :personal, owner_id: owner_id} = one
      assert owner_id == ctx.writer.id

      assert [%{origin: :person}] =
               KnowledgeMemory
               |> Ash.Query.filter(owner_id == ^owner_id)
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    end

    test "a save that is refused keeps My notebook picked, and makes none", ctx do
      {:ok, view, _html} = open_knowledge(ctx.conn)

      view
      |> element("[data-testid='knowledge-head-automation.knowledge.add_note']")
      |> render_click()

      form = "[id^=knowledge-note-form] form"
      view |> form(form, %{"form" => %{"kind" => "web_page"}}) |> render_change()
      picked = %{"title" => "Inside", "link" => "https://127.0.0.1/x"}

      view
      |> form(form, %{"form" => Map.put(picked, "memory_id", value_of(view, "My notebook"))})
      |> render_submit()

      assert has_element?(view, "[name='form[memory_id]'][value='#{ctx.writer.id}'][checked]")

      refute KnowledgeMemory
             |> Ash.Query.filter(kind == :personal)
             |> Ash.exists?(tenant: ctx.site.id, authorize?: false)
    end

    test "opening the form makes no notebook", ctx do
      {:ok, view, _html} = open_knowledge(ctx.conn)

      view
      |> element("[data-testid='knowledge-head-automation.knowledge.add_note']")
      |> render_click()

      assert value_of(view, "My notebook") == ctx.writer.id

      refute KnowledgeMemory
             |> Ash.Query.filter(kind == :personal)
             |> Ash.exists?(tenant: ctx.site.id, authorize?: false)
    end

    test "a note in a shared memory says it asks, where to and who decides", ctx do
      text = ctx.conn |> add_note("Opening hours", ctx.memory.id) |> render() |> unmarked()

      assert text =~
               "&quot;Opening hours&quot; was saved for you alone and asks to be shared with everyone on this site. A person who may share notes decides."

      refute text =~ "Search finds it in a moment"
    end
  end

  test "Find a note says it finds by words while no model for embeddings is on", ctx do
    note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.") |> Kit.index!()

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn)
      assert text(view, "[data-testid=knowledge-find-title]") == ["Find a note"]

      assert text(view, "[data-testid=knowledge-find-words-only]") == [
               "By words until a model for embeddings is on"
             ]

      refute has_element?(view, "[data-testid=knowledge-find-legend]")

      view |> form("#knowledge-find-form") |> render_change(%{"q" => "refund fourteen days"})
      render_async(view)
      assert [hit | _rest] = text(view, "[data-testid=knowledge-hit]")
      assert hit =~ "3 of 3" and hit =~ "words" and hit =~ "Refund policy"
      refute hit =~ "1.00"
    end

    Kit.stub_embedder(ctx.site, [["refund", "money back"]])
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    assert text(view, "[data-testid=knowledge-find-title]") == ["Find by meaning"]
    assert has_element?(view, "[data-testid=knowledge-find-legend]")
    refute has_element?(view, "[data-testid=knowledge-find-words-only]")
  end

  test "Find by meaning says when it answered by words alone, and why", ctx do
    keeper =
      MishkaCmsCore.Test.Factory.create_user_with_permissions!(["admin:dashboard:automation:*"],
        site_id: ctx.site.id
      )

    # The gate stops the question's embed before a request is made, so none is stubbed here.
    Kit.on_provider!(ctx.site, actor: keeper, kind: "openai", keys: ["sk-test-find"])

    Kit.space!(ctx.site, "req_llm",
      model: "text-embedding-3-small",
      settings: %{"provider" => "openai"}
    )

    note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.") |> Kit.index!()
    MishkaAutomation.Test.Spend.budget!(ctx.site, cap: 5)
    MishkaAutomation.Test.Spend.usage!(ctx.site, cost: "5")

    for {conn, words} <- [{ctx.master_conn, "refund days"}, {ctx.site_admin_conn, "refund takes"}] do
      {:ok, view, _html} = open_knowledge(conn)
      refute has_element?(view, "[data-testid=knowledge-find-said]")
      view |> form("#knowledge-find-form") |> render_change(%{"q" => words})
      render_async(view)

      assert text(view, "[data-testid=knowledge-find-said]") == [
               "Searched by words alone. Held: the site's budget of the month is spent."
             ]

      assert [hit | _rest] = text(view, "[data-testid=knowledge-hit]")
      assert hit =~ "Refund policy"
    end
  end

  @tag :capture_log
  test "Find a note says which plugin failed: a hiding one refuses, an optional one is left out",
       ctx do
    note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.") |> Kit.index!()
    plug_in(Events.knowledge_search_before(), BrokenHelp)

    find = fn conn ->
      {:ok, view, _html} = open_knowledge(conn)
      view |> form("#knowledge-find-form") |> render_change(%{"q" => "refund"})
      render_async(view)
      view
    end

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      view = find.(conn)

      assert text(view, "[data-testid=knowledge-find-said]") == [
               "A plugin failed and was left out: #{inspect(BrokenHelp)}."
             ]

      assert [hit] = text(view, "[data-testid=knowledge-hit]")
      assert hit =~ "Refund policy"
    end

    plug_in(Events.knowledge_search_after(), BrokenGate)

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      view = find.(conn)
      assert text(view, "[data-testid=knowledge-hit]") == []
      assert [said] = text(view, "[data-testid=knowledge-find-empty]")

      assert said =~
               ~s("refund" was not searched: Refused: a plugin failed: #{inspect(BrokenGate)}.)
    end
  end

  test "a search that ended with no answer says so, never the hits of the question before it" do
    before = AsyncResult.ok(%{hits: [%{title: "Refund policy"}], said: nil})

    said =
      %{context: %{find: AsyncResult.failed(before, {:exit, :gone}), filters: %{"q" => "refund"}}}
      |> Map.put(:__changed__, nil)
      |> MishkaAutomationWeb.Knowledge.Sections.find()
      |> Phoenix.LiveViewTest.rendered_to_string()
      |> unmarked()

    assert said =~ "was not searched: The search stopped before it answered."
    refute said =~ "Refund policy"
  end

  test "Find a note labels a hit that holds few of the question's words a weak match", ctx do
    note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.") |> Kit.index!()
    note!(ctx, title: "Boxes", text: "Shipping boxes come in two sizes.") |> Kit.index!()

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn)

      view
      |> form("#knowledge-find-form")
      |> render_change(%{"q" => "refund takes fourteen days shipping"})

      render_async(view)
      assert [strong, weak] = text(view, "[data-testid=knowledge-hit]")
      assert strong =~ "Refund policy" and not (strong =~ "weak match")
      assert strong =~ "4 of 5" and weak =~ "1 of 5"
      assert weak =~ "Boxes" and weak =~ "weak match"
    end
  end

  test "a long question with no space, shown back when nothing is found, breaks inside its box",
       ctx do
    long = String.duplicate("a", 500)

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn)
      view |> form("#knowledge-find-form") |> render_change(%{"q" => long})
      render_async(view)

      assert [said] =
               text(view, ~S([data-testid=knowledge-find-empty] .\[overflow-wrap\:anywhere\]))

      assert said =~ long
    end
  end

  test "a second tab sees a new note with no reload", ctx do
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    assert titles(view) == []
    note!(ctx, title: "Arrived live")
    render_async(view)
    assert titles(view) == ["Arrived live"]
  end

  test "a memory card counts a note kept, moved or archived in another tab with no reload", ctx do
    shelf = Kit.memory!(ctx.site, name: "Shelf", actor: ctx.site_admin)
    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    render_async(view)

    count = fn memory ->
      view
      |> text(
        "[data-testid=knowledge-memory][data-id='#{memory.id}'] [data-testid=knowledge-memory-count]"
      )
      |> List.first()
    end

    notes = &(&1 |> MishkaAutomationWeb.Knowledge.Words.notes() |> unmarked())
    assert count.(ctx.memory) == notes.(0)
    note = note!(ctx, title: "Counted")
    render_async(view)
    assert count.(ctx.memory) == notes.(1)

    moved =
      note
      |> Ash.Changeset.for_update(:move, %{memory_id: shelf.id, why: "It is the shelf's"},
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )
      |> Ash.update!()

    render_async(view)
    assert count.(ctx.memory) == notes.(0)
    assert count.(shelf) == notes.(1)

    :ok = MishkaAutomation.archive_note!(moved, actor: ctx.site_admin)
    render_async(view)
    assert count.(shelf) == notes.(0)
  end

  test "another site's notes never show here", ctx do
    note!(ctx, title: "Only here")
    other = create_site!()
    :ok = MishkaCmsCore.Install.Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(other.id)
    {:ok, elsewhere} = MishkaAutomation.Knowledge.site_memory(other.id)
    note!(ctx, title: "Kept elsewhere", memory: elsewhere, actor: ctx.master, site_id: other.id)

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn)
      assert titles(view) == ["Only here"]
      refute render(view) =~ "Kept elsewhere"
    end
  end

  test "the trail shows a note that replaced another, the older one marked old", ctx do
    first = note!(ctx, title: "Pricing, launch")
    note!(ctx, title: "Pricing, now", replaces_id: first.id)

    first
    |> Ash.Changeset.for_update(:make_old, %{why: "Prices changed"},
      actor: ctx.site_admin,
      tenant: ctx.site.id
    )
    |> Ash.update!()

    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)

    assert text(view, "[data-testid=knowledge-trail-note] .font-bold") == [
             "Pricing, now",
             "Pricing, launch"
           ]

    assert text(view, "[data-testid=knowledge-trail]") |> hd() =~ "Prices changed"
  end

  test "the page's reads stay few", ctx do
    for n <- 1..6, do: note!(ctx, title: "Note #{n}")
    user = MishkaCmsCore.Accounts.Checks.AccessPermissions.with_permissions(ctx.site_admin)

    {_numbers, counted} =
      queries(fn -> MishkaAutomation.Knowledge.PageReads.numbers(user, ctx.site.id) end)

    assert length(counted) <= 6

    {_kinds, counted} =
      queries(fn -> MishkaAutomation.Knowledge.PageReads.kinds(user, ctx.site.id, %{}) end)

    assert Enum.count_until(counted, 3) <= 2

    {_trail, counted} =
      queries(fn -> MishkaAutomation.Knowledge.PageReads.trail(user, ctx.site.id) end)

    assert Enum.count_until(counted, 4) <= 3
  end

  test "the numbers wait with a skeleton and no words before they are read" do
    html =
      render_component(&MishkaAutomationWeb.Knowledge.Sections.numbers/1,
        context: %{numbers: Phoenix.LiveView.AsyncResult.loading()}
      )

    assert html =~ "mk-skel"
    refute html =~ "false"
  end

  test "a count has its thousands apart, and one that was not read is 0" do
    numbers = %{notes: %{total: 5882, scopes: 6, waiting: 0}, pieces: nil, searches: nil}

    html =
      render_component(&MishkaAutomationWeb.Knowledge.Sections.numbers/1,
        context: %{numbers: Phoenix.LiveView.AsyncResult.ok(numbers)}
      )

    assert html =~ "5,882"

    assert MishkaAutomationWeb.Knowledge.Sections.count_line(0, nil, false) =~
             MishkaCmsCore.Localized.number(0)
  end
end
