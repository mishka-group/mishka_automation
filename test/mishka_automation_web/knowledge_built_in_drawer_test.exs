# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.KnowledgeBuiltInDrawerTest do
  @moduledoc """
  The built-in memory system's drawer on Knowledge (#233, #236, design board Knowledge): its
  chips, its model for embeddings, how much is embedded and waits to be, its usual search time
  and its size, read from the site's own rows, and Open its settings, which opens Settings'
  Knowledge part. The waiting count moves while the drawer is open, as a batch is embedded. As a
  master and as a site admin.
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.ConnCase, only: [settled: 1]
  import MishkaAutomation.Test.Knowledge, only: [index!: 1, embed!: 1, stub_embedder: 2]

  defp text(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" ")))
  end

  defp open_drawer(conn) do
    {:ok, view, _html} = open_knowledge(conn)
    render_async(view)
    view |> element("[data-testid=knowledge-system-built_in]") |> render_click()
    render_async(view)
    view
  end

  test "with no model it says search is by words, counts the notes and pieces and their size",
       ctx do
    note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
    note!(ctx, title: "Parcels", text: "Parcels leave the warehouse on Monday.")
    index!(ctx.site)

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      view = open_drawer(conn)

      assert has_element?(view, "[data-testid=knowledge-system-drawer-built-in]")
      assert text(view, "[data-testid=knowledge-system-chips]") == ["2 notes 2 pieces"]
      assert text(view, "[data-testid=knowledge-system-model]") == ["none, search is by words"]

      assert text(view, "[data-testid=knowledge-system-to-embed]") == [
               "nothing: search reads the words"
             ]

      assert text(view, "[data-testid=knowledge-system-usual]") == ["none timed yet"]
      assert [size] = text(view, "[data-testid=knowledge-system-size]")
      assert size =~ ~r/^\d+ B$/

      assert view
             |> element("[data-testid=knowledge-system-settings]")
             |> render() =~ "section=knowledge"
    end
  end

  test "with a model it names it, and the pieces that wait leave the count as they are embedded",
       ctx do
    note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
    index!(ctx.site)
    stub_embedder(ctx.site, [["refund", "money back"]])

    view = open_drawer(ctx.site_admin_conn)

    assert text(view, "[data-testid=knowledge-system-model]") == ["concepts"]
    assert text(view, "[data-testid=knowledge-system-to-embed]") == ["1 piece"]
    assert text(view, "[data-testid=knowledge-system-embedded]") == ["0% of the pieces"]

    topic = "automation:knowledge_space:#{ctx.site.id}:changed"
    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)
    embed!(ctx.site)
    assert_receive %Phoenix.Socket.Broadcast{topic: ^topic}

    settled(view)

    assert text(view, "[data-testid=knowledge-system-to-embed]") == ["0 pieces"]
    assert text(view, "[data-testid=knowledge-system-embedded]") == ["100% of the pieces"]
    refute has_element?(view, "[data-testid=knowledge-system-stopped]")
  end

  @tag :capture_log
  test "with a model that cannot be asked it says so once, whatever is embedded already", ctx do
    note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
    index!(ctx.site)
    space = stub_embedder(ctx.site, [["refund", "money back"]])
    embed!(ctx.site)
    Ash.Seed.update!(space, %{model: "gone"})
    MishkaAutomation.Knowledge.Spaces.forget(ctx.site.id)
    embed!(ctx.site)

    view = open_drawer(ctx.site_admin_conn)
    assert unmarked(render(view)) =~ "all embedded; the embedding model can&#39;t be asked now"

    assert has_element?(
             view,
             "a[data-testid=knowledge-number-pieces-fix][href$='section=knowledge']"
           )

    refute unmarked(render(view)) =~ "100% embedded"
    assert [why] = text(view, "[data-testid=knowledge-system-stopped]")
    assert why =~ "Nothing new is embedded now: Its embedder does not offer this model now."

    note!(ctx, title: "Parcels", text: "Parcels leave the warehouse on Monday.")
    index!(ctx.site)
    view = open_drawer(ctx.site_admin_conn)

    assert unmarked(render(view)) =~
             "1 waits for the embedding model, which can&#39;t be asked now"
  end
end
