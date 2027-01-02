# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.KnowledgeEverySitePageTest do
  @moduledoc """
  Knowledge for a master on All sites: every section shows all sites' data, each row with its site, the
  Site filter narrows the whole page to one, a window that adds something asks for the site, and what is
  done to a row is done on the row's own site. A site admin sees none of it, by address or by event.
  """
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Knowledge,
    only: [index!: 1, run_captures!: 0, serve_page: 1, source!: 3]

  require Ash.Query

  alias MishkaAutomation.{KnowledgeCapture, KnowledgeMemory, KnowledgeNote, KnowledgeSource}
  alias MishkaAutomation.Test.Knowledge, as: Kit
  alias MishkaAutomation.Test.KnowledgePageCase
  alias MishkaCmsCore.Accounts.AdminSite

  @path "/admin/dashboard/automation/knowledge"

  setup ctx do
    other = create_site!()
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(other.id)
    {:ok, other_memory} = MishkaAutomation.Knowledge.site_memory(other.id)

    other_admin =
      create_user_with_permissions!(KnowledgePageCase.admin_permissions(), site_id: other.id)

    here = note!(ctx, title: "Refunds here", text: "A refund takes 14 days.")

    there =
      Kit.note!(other_memory,
        title: "Refunds there",
        text: "A refund takes 30 days.",
        actor: other_admin
      )

    index!(ctx.site)
    AdminSite.keep(ctx.master, "all")

    %{
      other: other,
      other_memory: other_memory,
      other_admin: other_admin,
      here: here,
      there: there,
      all_conn: log_in(build_conn_for_host(), ctx.master)
    }
  end

  defp text(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" ")))
  end

  defp titles(view), do: view |> text("[data-testid=knowledge-note-title]") |> Enum.sort()

  defp words_of(note) do
    opts = [tenant: note.site_id, authorize?: false, load: [:current_version]]
    Ash.get!(KnowledgeNote, note.id, opts).current_version.text
  end

  defp pick(view, window, site) do
    list = window <> " [id^=search-select-][id$=-site_id]"

    view
    |> element(list)
    |> render_hook("relation_search", %{"filter" => "site_id", "value" => unmarked(site.name)})

    view |> element(list <> " [role=option]", unmarked(site.name)) |> render_click()
    settled(view)
  end

  defp narrow(view, site_id) do
    view
    |> with_target("#knowledge-site")
    |> render_click("relation_select", %{"filter" => "site", "id" => site_id})

    settled(view)
  end

  describe "a master on All sites" do
    test "sees both sites' notes, memories and numbers, each with its site", ctx do
      {:ok, view, _html} = open_knowledge(ctx.all_conn)

      refute has_element?(view, "[data-testid=knowledge-pick-site]")
      assert titles(view) == ["Refunds here", "Refunds there"]
      assert text(view, "[data-testid=knowledge-number-notes] .mk-tick") == ["2"]

      for site <- [ctx.site, ctx.other] do
        name = unmarked(site.name)
        assert name in text(view, "[data-testid=knowledge-note-site]")
        assert name in text(view, "[data-testid=knowledge-memory-site]")
      end
    end

    test "finds the notes of every site by their words, each hit with its site", ctx do
      {:ok, view, _html} = open_knowledge(ctx.all_conn, :knowledge, nil, q: "refund")

      assert view |> text("[data-testid=knowledge-hit-site]") |> Enum.sort() ==
               Enum.sort([unmarked(ctx.site.name), unmarked(ctx.other.name)])
    end

    test "narrows the whole page to one site, and back", ctx do
      {:ok, view, _html} = open_knowledge(ctx.all_conn)

      narrow(view, ctx.other.id)
      assert_patched(view, @path <> "?site=" <> ctx.other.id)
      assert titles(view) == ["Refunds there"]
      assert text(view, "[data-testid=knowledge-number-notes] .mk-tick") == ["1"]
      assert text(view, "[data-testid=knowledge-note-site]") == []
      assert AdminSite.chosen(ctx.master) == AdminSite.all()

      narrow(view, "all")
      assert titles(view) == ["Refunds here", "Refunds there"]
    end

    test "follows a note added on another site, with its site", ctx do
      {:ok, view, _html} = open_knowledge(ctx.all_conn)
      Kit.note!(ctx.other_memory, title: "Later there", actor: ctx.other_admin)
      Kit.note!(nil, title: "Mine alone", actor: ctx.other_admin)

      view = settled(view)
      refute render(view) =~ "Mine alone"
      assert "Later there" in titles(view)
      assert length(text(view, "[data-testid=knowledge-note-site]")) == 3
    end

    test "never sees another person's own note, nor a count of it", ctx do
      Kit.note!(nil, title: "Mine alone", text: "A refund secret.", actor: ctx.other_admin)
      index!(ctx.other)

      {:ok, view, html} = open_knowledge(ctx.all_conn, :knowledge, nil, q: "secret")
      refute html =~ "Mine alone"
      assert text(view, "[data-testid=knowledge-number-notes] .mk-tick") == ["2"]
      assert has_element?(view, "[data-testid=knowledge-find-empty]")
    end

    test "adds a memory on the site picked in its window, and none without one", ctx do
      {:ok, view, _html} = open_knowledge(ctx.all_conn)
      view |> element("[data-testid=knowledge-add-memory]") |> render_click()
      window = "#knowledge-memory-window"
      values = %{"form" => %{"name" => "Shelf", "kind" => "shared"}}

      view |> form(window <> " form", values) |> render_submit()
      assert shelves(ctx) == []

      pick(view, window, ctx.other)
      view |> form(window <> " form", values) |> render_submit()
      assert [%{site_id: site_id}] = shelves(ctx)
      assert site_id == ctx.other.id
    end

    test "captures a link on the site picked beside it, and places it there", ctx do
      serve_page("<html><head><title>Kept there</title></head><body><p>A page.</p></body></html>")
      {:ok, view, _html} = open_knowledge(ctx.all_conn)
      form = "[id^=knowledge-capture-form] form"
      values = %{"form" => %{"source" => "link", "url" => "https://docs.example.com/kept"}}

      view |> form(form, values) |> render_submit()
      assert unmarked(render(view)) =~ "Pick the site to keep it on."
      assert captures() == []

      pick(view, "[id^=knowledge-capture-form]", ctx.other)
      view |> form(form, values) |> render_submit()
      run_captures!()
      view = settled(view)

      assert text(view, "[data-testid=knowledge-capture-site]") == [unmarked(ctx.other.name)]

      view
      |> element("[data-testid=knowledge-capture-place][data-place=personal]")
      |> render_click()

      assert [%{site_id: site_id, state: :saved, note_id: note_id}] = captures()
      assert site_id == ctx.other.id

      assert Ash.get!(KnowledgeNote, note_id, tenant: ctx.other.id, authorize?: false).owner_id ==
               ctx.master.id
    end

    test "turns a source of another site off from its row, on that site", ctx do
      source =
        source!(ctx.other_memory, ctx.other_admin, address: "https://docs.example.com/feed.xml")

      {:ok, view, _html} = open_knowledge(ctx.all_conn)
      assert text(view, "[data-testid=knowledge-source-site]") == [unmarked(ctx.other.name)]

      view |> element("[data-testid=knowledge-source-switch]") |> render_click()
      refute source(source).on

      view |> element("[data-testid=knowledge-source-open]") |> render_click()

      assert text(view, "[data-testid=knowledge-source-drawer-site]") == [
               unmarked(ctx.other.name)
             ]

      view |> element("[data-testid=knowledge-source-edit]") |> render_click()
      assert has_element?(view, "[id^=knowledge-source-form] form")
    end

    test "cleans what a memory of another site holds, and nothing else", ctx do
      page = [
        title: "Mug",
        kind: :web_page,
        text: "# Mug\n\nSkip to content\n\nA mug holds 300 ml."
      ]

      theirs = Kit.note!(ctx.other_memory, [actor: ctx.other_admin] ++ page)
      ours = note!(ctx, page)

      {:ok, view, _html} =
        open_knowledge(ctx.all_conn, :knowledge, nil, mem: ctx.other_memory.id)

      view |> element("[data-testid=knowledge-tidy-clean]") |> render_click()
      assert view |> settled() |> render() |> unmarked() =~ "Captured here: 1 note."
      render_submit(view, "question_confirm", %{})
      Kit.tidy_memories!()
      refute words_of(theirs) =~ "Skip to content"
      assert words_of(ours) =~ "Skip to content"

      view |> settled() |> element("[data-testid=knowledge-tidy-undo]") |> render_click()
      Kit.tidy_memories!()
      assert words_of(theirs) =~ "Skip to content"
    end

    test "answers a share request of another site from its row", ctx do
      writer =
        Kit.reader(ctx.other,
          permissions: [
            "admin:dashboard:automation:knowledge",
            "admin:dashboard:automation:knowledge:write"
          ]
        )

      note = Kit.note!(ctx.other_memory, title: "Ask there", scope: :site, actor: writer)
      {:ok, view, _html} = open_knowledge(ctx.all_conn)
      assert text(view, "[data-testid=knowledge-share-site]") == [unmarked(ctx.other.name)]

      view |> element("[data-testid=knowledge-share-approve]") |> render_click()

      view
      |> form("#knowledge-share-approve-window form")
      |> render_submit(%{"form" => %{"to_scope" => "site", "again" => "90", "why" => "For all"}})

      assert %{scope: :site, state: :fresh} =
               Ash.get!(KnowledgeNote, note.id, tenant: ctx.other.id, authorize?: false)
    end
  end

  describe "a site admin" do
    test "gets nothing of another site from its address", ctx do
      {:ok, view, _html} =
        open_knowledge(ctx.site_admin_conn, :knowledge, nil, site: ctx.other.id, q: "refund")

      assert titles(view) == ["Refunds here"]
      assert length(text(view, "[data-testid=knowledge-hit]")) == 1
      refute has_element?(view, "[data-testid=knowledge-site]")
    end

    test "gets nothing of another site by event", ctx do
      source =
        source!(ctx.other_memory, ctx.other_admin,
          address: "https://not-yours.example.com/feed.xml"
        )

      {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)

      for event <- ~w(knowledge_source knowledge_source_switch knowledge_run_source
                      knowledge_do_remove_source knowledge_edit_source) do
        render_click(view, event, %{"id" => source.id})
      end

      for event <- ~w(knowledge_clean knowledge_do_clean knowledge_undo_clean) do
        render_click(view, event, %{"id" => ctx.other_memory.id})
        settled(view)
      end

      assert %{tidy: nil} =
               Ash.reload!(ctx.other_memory, tenant: ctx.other.id, authorize?: false)

      assert %{on: true, archived_at: nil, state: :idle} = source(source)
      refute has_element?(view, "[data-testid=knowledge-source-drawer-body]")
      refute unmarked(render(view)) =~ "not-yours.example.com"

      send(view.pid, {:site_picked, ctx.other.id})
      assert view |> settled() |> titles() == ["Refunds here"]
    end

    test "cannot capture on another site by naming it in the form", ctx do
      {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)

      view
      |> element("[id^=knowledge-capture-form] form")
      |> render_submit(%{
        "form" => %{
          "source" => "text",
          "text" => "Kept on another site.",
          "site_id" => ctx.other.id
        }
      })

      assert Enum.all?(captures(), &(&1.site_id == ctx.site.id))
    end
  end

  test "a master on another site sees that site alone", ctx do
    AdminSite.keep(ctx.master, ctx.other.id)
    {:ok, view, _html} = open_knowledge(log_in(build_conn_for_host(), ctx.master))
    assert titles(view) == ["Refunds there"]
    refute has_element?(view, "[data-testid=knowledge-site]")
  end

  defp shelves(ctx) do
    query = Ash.Query.filter(KnowledgeMemory, name == "Shelf")
    Enum.flat_map([ctx.site, ctx.other], &Ash.read!(query, tenant: &1.id, authorize?: false))
  end

  defp captures do
    KnowledgeCapture
    |> Ash.Query.for_read(:engine_read, %{}, authorize?: false)
    |> Ash.read!(page: false)
  end

  defp source(source),
    do: Ash.get!(KnowledgeSource, source.id, tenant: source.site_id, authorize?: false)
end
