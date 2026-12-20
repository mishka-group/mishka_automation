# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.ReferenceStore do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Test.KnowledgeReferenceSystem]}}
end

defmodule MishkaAutomationWeb.KnowledgeStorePageTest do
  @moduledoc """
  Knowledge's parts for a memory system a plugin added (#243, design board Knowledge): the chip
  of the store opens its drawer, which says where the notes are kept and which memories keep
  theirs there; the "Add a system through a plugin" drawer names the installed ones; a note kept
  there shows its pieces as the store reads them back. As a master and as a site admin. The store
  is the test-only reference system (`MishkaAutomation.Test.KnowledgeReferenceSystem`).
  """

  use MishkaAutomation.Test.KnowledgePageCase

  alias MishkaAutomation.Test.Knowledge, as: Kit

  @moduletag :capture_log

  setup %{site: site, site_admin: site_admin} do
    :ok =
      MishkaAutomation.Test.Case.plug_in(
        :memory_systems,
        MishkaAutomation.Test.Hooks.ReferenceStore
      )

    memory =
      Kit.memory!(site, system: "test.reference", name: "Kept elsewhere", actor: site_admin)

    %{store_memory: memory}
  end

  defp text(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.split() |> Enum.join(" ")))
  end

  test "the store's chip opens its drawer with the memories that keep notes there", ctx do
    note!(ctx, memory: ctx.store_memory, title: "Desk hours", text: "The desk opens at nine.")
    Kit.index!(ctx.site)

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn)
      view |> element("[data-testid='knowledge-system-test.reference']") |> render_click()
      render_async(view)

      assert has_element?(view, "[data-testid=knowledge-system-drawer-store]")
      assert text(view, "[data-testid=knowledge-system-notes]") == ["1 note"]
      assert [used_by] = text(view, "[data-testid=knowledge-system-memory]")
      assert used_by =~ "Kept elsewhere"
    end
  end

  test "the plugin drawer shows the real hook and names the installed store", ctx do
    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn)
      view |> element("[data-testid=knowledge-system-plugin]") |> render_click()

      html = render(view)
      assert html =~ "use MishkaAutomation.Knowledge.System"
      assert html =~ "automation:memory"
      refute html =~ "#243"
      assert [note] = text(view, "[data-testid=knowledge-system-plugin-note]")
      assert note =~ "Reference store"
    end
  end

  test "a note kept in the store shows its pieces and who finds it", ctx do
    note =
      note!(ctx, memory: ctx.store_memory, title: "Desk hours", text: "The desk opens at nine.")

    Kit.index!(ctx.site)

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_knowledge(conn, :note, note)
      assert [piece] = text(view, "[data-testid=knowledge-note-piece]")
      assert piece =~ "The desk opens at nine."

      {:ok, view, _html} = open_knowledge(conn, :note, note, tab: "sharing")

      assert has_element?(
               view,
               "[data-testid=knowledge-note-who][data-key=own][data-answer=yes]"
             )
    end
  end
end
