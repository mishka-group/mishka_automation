# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.KnowledgeLinkedPageTest do
  @moduledoc """
  Knowledge's parts for a memory of a linked system (#239, design board Knowledge): its card
  counts the pages it searches and says read only; picked, the Notes list says they are searched
  where they are and Add a note is not offered; its system's drawer says what it is, which
  memories read it, and, like the built-in one, lists the items that wait or failed, with Try
  again and Skip. The linked source is the test shelf (`MishkaAutomation.Test.KnowledgeShelf`).
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.ConnCase, only: [settled: 1]

  require Ash.Query

  alias MishkaAutomation.Knowledge.{NoteForm, Source}
  alias MishkaAutomation.KnowledgeItem
  alias MishkaAutomation.Test.Knowledge, as: Kit
  alias MishkaAutomation.Test.KnowledgeShelf
  alias MishkaAutomation.Test.KnowledgeShelf.ShelfPage
  alias MishkaAutomation.Triggers.Taps

  @moduletag :capture_log

  setup %{site: site} do
    plug_in(Source.event(), KnowledgeShelf.Sources)
    on_exit(fn -> Taps.put(site.id, %{}) end)
    :ok
  end

  defp text(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" ")))
  end

  defp shelf!(site, count) do
    for n <- 1..count do
      ShelfPage
      |> Ash.Changeset.for_create(
        :write,
        %{
          site_id: site.id,
          slug: "p#{n}",
          title: "Page #{n}",
          lead: "<p>Refunds take #{n} days.</p>"
        },
        tenant: site.id,
        authorize?: false
      )
      |> Ash.create!()
    end
  end

  defp linked!(%{site: site}) do
    shelf!(site, 3)
    memory = Kit.linked_memory!(site, "test.shelf", name: "Shelf answers")
    Kit.sweep!(site)
    memory
  end

  defp card(_view, memory), do: "[data-testid=knowledge-memory][data-id='#{memory.id}']"

  test "a linked memory's card counts its pages and says read only", ctx do
    memory = linked!(ctx)

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn)

      assert text(view, card(view, memory) <> " [data-testid=knowledge-memory-count]") == [
               "3 pages"
             ]

      assert [used] = text(view, card(view, memory) <> " [data-testid=knowledge-memory-used]")
      assert used =~ "read only"

      assert text(view, "[data-testid=knowledge-memory-count]") |> Enum.member?("no notes yet")
    end
  end

  test "picked, its Notes say its pages are searched where they are, and Add a note is gone",
       ctx do
    memory = linked!(ctx)
    note!(ctx, title: "Refund policy")

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn)
      assert has_element?(view, "[data-testid='knowledge-head-automation.knowledge.add_note']")

      view |> element(card(view, memory)) |> render_click()
      settled(view)

      assert [said] = text(view, "[data-testid=knowledge-notes-linked]")
      assert said =~ "Read only · searched where they are in"
      assert said =~ "Its 3 pages are searched where they are"
      assert text(view, "[data-testid=knowledge-notes-of]") == ["Notes in Shelf answers"]
      assert [count] = text(view, "[data-testid=knowledge-notes-count]")
      assert count =~ "3 pages · read only, from"

      assert view |> text("[data-testid=knowledge-memory-page-title]") |> Enum.sort() ==
               ["Page 1", "Page 2", "Page 3"]

      assert has_element?(view, "[data-testid=knowledge-memory-page][data-state]")
      refute has_element?(view, "[data-testid=knowledge-note-title]")
      refute has_element?(view, "[data-testid='knowledge-head-automation.knowledge.add_note']")

      view |> element(card(view, memory)) |> render_click()
      render_async(view)
      refute has_element?(view, "[data-testid=knowledge-notes-linked]")
      assert has_element?(view, "[data-testid='knowledge-head-automation.knowledge.add_note']")
    end
  end

  test "the note form offers no memory of a linked system", ctx do
    memory = linked!(ctx)
    ids = ctx.site_admin |> NoteForm.writable(ctx.site.id) |> Enum.map(& &1.id)

    assert ctx.memory.id in ids
    refute memory.id in ids
  end

  test "a linked system's drawer says what it is and which memories read it", ctx do
    memory = linked!(ctx)

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn)
      view |> element("[data-testid='knowledge-system-test.shelf']") |> render_click()
      render_async(view)

      assert has_element?(view, "[data-testid=knowledge-system-drawer-linked]")
      assert text(view, "[data-testid=knowledge-system-pages]") == ["3 pages"]
      assert [used_by] = text(view, "[data-testid=knowledge-system-memory]")
      assert used_by =~ memory.name
      assert has_element?(view, "[data-testid=knowledge-waiting-empty]")
    end
  end

  test "the built-in drawer lists a failed item; Skip takes it away live", ctx do
    note = note!(ctx, title: "Desk mail", text: "Write to desk@shop.co for a refund.")
    Kit.index!(ctx.site)
    assert %{state: :failed} = Kit.item(note)

    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn)
    view |> element("[data-testid=knowledge-system-built_in]") |> render_click()
    render_async(view)

    row = "[data-testid=knowledge-waiting-item][data-state=failed]"
    assert [line] = text(view, row)
    assert line =~ "Desk mail"
    assert line =~ "an email address"
    assert has_element?(view, row <> " button[phx-value-event=try_again]")

    view |> element(row <> " button[phx-value-event=skip]") |> render_click()
    settled(view)

    assert %{state: :skipped} = Kit.item(note)
    refute has_element?(view, "[data-testid=knowledge-waiting-item]")
    assert has_element?(view, "[data-testid=knowledge-waiting-empty]")
  end

  test "Index it anyway lets a text that looks private be found, as a master and a site admin",
       ctx do
    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      note = note!(ctx, title: "Desk mail", text: "Write to desk@shop.co for a refund.")
      Kit.index!(ctx.site)

      {:ok, view, _html} = open_knowledge(conn)
      view |> element("[data-testid=knowledge-system-built_in]") |> render_click()
      render_async(view)

      view
      |> element("[data-testid=knowledge-waiting-item] button[phx-value-event=index_anyway]")
      |> render_click()

      Kit.index!(ctx.site)
      assert %{state: :fresh, index_private: true} = Kit.item(note)
    end
  end

  test "Try again marks a failed item waiting for its index job, as a master", ctx do
    note = note!(ctx, title: "Desk mail", text: "Write to desk@shop.co for a refund.")
    Kit.index!(ctx.site)

    {:ok, view, _html} = open_knowledge(ctx.master_conn)
    view |> element("[data-testid=knowledge-system-built_in]") |> render_click()
    render_async(view)

    view
    |> element("[data-testid=knowledge-waiting-item] button[phx-value-event=try_again]")
    |> render_click()

    assert %{state: :stale} =
             KnowledgeItem
             |> Ash.Query.filter(note_id == ^note.id)
             |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end
end
