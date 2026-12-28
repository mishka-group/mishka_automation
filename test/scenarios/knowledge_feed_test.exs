# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.KnowledgeFeedTest do
  @moduledoc """
  A support project follows its help centre's Atom feed as a Knowledge source: the first run keeps the new
  entries as notes up to the day's cap and holds the rest for tomorrow; tomorrow's run keeps the
  one held, keeps a changed entry as a new version of its note and leaves the same ones alone; a
  third run keeps nothing. Search finds what each run kept, the changed text included. On the
  Knowledge page, Run it now queues the source, its job reads the feed and the drawer says what it
  kept; a second Run it now keeps nothing twice.

  The feed is answered by a `Req.Test` stub (`MishkaAutomation.Test.Knowledge.serve_site/1`),
  no internet; the clock of a run is its `now:` option. The page serves `localhost`, which the node
  caches, so this module runs on its own (`MishkaAutomation.Test.KnowledgePageCase`).
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.ConnCase, only: [settled: 1]

  import MishkaAutomation.Test.Knowledge,
    only: [
      search: 3,
      assert_found: 3,
      refute_found: 3,
      run_source!: 2,
      run_sources!: 0,
      serve_site: 1,
      source!: 3
    ]

  require Ash.Query

  alias MishkaAutomation.Knowledge.Sources
  alias MishkaAutomation.{KnowledgeNote, KnowledgeNoteVersion, KnowledgeSource}

  @address "https://help.example.com/feed.atom"

  @entries [
    {"refunds", "Refund window", "A refund is paid within fourteen days of the request."},
    {"parcels", "Parcel days", "Parcels leave the warehouse every Monday and Thursday."},
    {"returns", "Returns label", "A returns label is printed from the order page."},
    {"gift-cards", "Gift cards", "A gift card never runs out and works on every store."}
  ]

  setup ctx do
    project = create_project!(%{name: "Support"}, actor: ctx.site_admin, tenant: ctx.site.id)
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(ctx.site.id)

    memory =
      MishkaAutomation.KnowledgeMemory
      |> Ash.Query.filter(project_id == ^project.id)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

    %{memory: memory, project: project}
  end

  defp atom(entries) do
    body =
      Enum.map_join(entries, "\n", fn {id, title, text} ->
        """
        <entry>
          <id>tag:help.example.com,2026:#{id}</id>
          <title>#{title}</title>
          <link rel="alternate" href="https://help.example.com/articles/#{id}"/>
          <updated>2026-12-19T09:00:00Z</updated>
          <content type="text">#{text}</content>
        </entry>
        """
      end)

    {"application/atom+xml",
     ~s(<?xml version="1.0" encoding="utf-8"?><feed xmlns="http://www.w3.org/2005/Atom"><title>Help centre</title><id>tag:help.example.com,2026:feed</id><updated>2026-12-19T09:00:00Z</updated>#{body}</feed>)}
  end

  defp serve(entries), do: serve_site(%{"/feed.atom" => atom(entries)})

  defp notes(ctx) do
    KnowledgeNote
    |> Ash.Query.filter(memory_id == ^ctx.memory.id)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Map.new(&{&1.title, &1})
  end

  defp versions(note) do
    KnowledgeNoteVersion
    |> Ash.Query.filter(note_id == ^note.id)
    |> Ash.Query.sort(number: :asc)
    |> Ash.read!(tenant: note.site_id, authorize?: false)
  end

  defp source(record),
    do: Ash.get!(KnowledgeSource, record.id, tenant: record.site_id, authorize?: false)

  defp text(view, selector) do
    view
    |> settled()
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> LazyHTML.text()
    |> unmarked()
  end

  test "a feed keeps its new entries up to the day's cap, a changed one as a new version, and none twice",
       ctx do
    capped = watch_telemetry([Sources.capped_event()])
    serve(@entries)
    feed = source!(ctx.memory, ctx.site_admin, address: @address, cap: 3)
    today = ~U[2026-12-20 10:00:00Z]

    first = run_source!(feed, now: today)

    assert %{"found" => 4, "kept" => 3, "waiting" => 1} = first.last_run
    assert DateTime.compare(first.next_run_at, ~U[2026-12-21 00:00:00Z]) == :eq
    assert_received {_capped, ^capped, %{count: 1}, %{source_id: id}}
    assert id == feed.id

    kept = notes(ctx)
    assert map_size(kept) == 3
    refute Map.has_key?(kept, "Gift cards")

    assert %{kind: :article, scope: :project, source: "help.example.com/articles/refunds"} =
             kept["Refund window"]

    ctx.site_admin
    |> search("parcels warehouse monday", [])
    |> assert_found(kept["Parcel days"], within: 1)
    |> refute_found(kept["Refund window"], [])

    changed =
      List.replace_at(
        @entries,
        0,
        {"refunds", "Refund window", "A refund is paid within ten days of the request."}
      )

    serve(changed)
    tomorrow = run_source!(first, now: ~U[2026-12-21 03:00:00Z])

    assert %{"found" => 4, "kept" => 1, "changed" => 1, "unchanged" => 2, "waiting" => 0} =
             Map.take(tomorrow.last_run, ~w(found kept changed unchanged waiting))

    kept = notes(ctx)
    assert map_size(kept) == 4

    assert [%{number: 1}, %{number: 2, text: text}] = versions(kept["Refund window"])
    assert text =~ "ten days"
    assert [_one] = versions(kept["Parcel days"])

    ctx.site_admin
    |> search("refund ten days", [])
    |> assert_found(kept["Refund window"], within: 1)

    ctx.site_admin
    |> search("gift card store", [])
    |> assert_found(kept["Gift cards"], within: 1)

    again = run_source!(tomorrow, now: ~U[2026-12-22 03:00:00Z])

    assert %{"found" => 4, "kept" => 0, "changed" => 0, "unchanged" => 4} =
             Map.take(again.last_run, ~w(found kept changed unchanged))

    assert map_size(notes(ctx)) == 4
  end

  test "Run it now on the page reads the feed, its drawer says what it kept, and a second one keeps nothing twice",
       ctx do
    serve(Enum.take(@entries, 2))
    feed = source!(ctx.memory, ctx.site_admin, address: @address)

    for conn <- [ctx.site_admin_conn, ctx.master_conn] do
      {:ok, view, _html} = open_knowledge(conn)
      view |> element("[data-testid=knowledge-source-open]") |> render_click()
      view |> element("[data-testid=knowledge-source-run]") |> render_click()
      assert unmarked(render(view)) =~ "is checking for something new."

      run_sources!()
      assert text(view, "[data-testid=knowledge-source-last-run]") =~ "2 found"
    end

    assert %{"found" => 2, "kept" => 0, "unchanged" => 2} = source(feed).last_run
    assert ctx |> notes() |> Map.keys() |> Enum.sort() == ["Parcel days", "Refund window"]
  end
end
