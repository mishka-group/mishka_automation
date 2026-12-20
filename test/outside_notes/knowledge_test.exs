# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule OutsideNotes.KnowledgeTest do
  @moduledoc """
  `OutsideNotes` plugged into Knowledge through its hooks alone, proven with the test kit alone
  (#244): its articles are searched as their reader may read them, its embedder makes the
  search hybrid, its reranker orders the hits, its capture keeps an article as a note, and the
  eval cases it ships pass.
  """

  # `plug_in/3` rebuilds the node's events, so the test is sync.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge
  import MishkaAutomation.Test.KnowledgeEval

  @moduletag :capture_log

  @embed [:mishka_cms, :automation_knowledge, :embed, :stop]
  @rerank [:mishka_cms, :automation_knowledge, :rerank, :stop]
  @search [:mishka_cms, :automation_knowledge, :search, :stop]

  setup :automation_site

  setup %{site: site, admin: admin} do
    :ok = plug_in("knowledge:sources", OutsideNotes.Knowledge.Sources)
    :ok = plug_in("knowledge:embedders", OutsideNotes.Knowledge.Embedders)
    :ok = plug_in("knowledge:rerankers", OutsideNotes.Knowledge.Rerankers)

    author = reader(site)

    articles = %{
      refunds: article!(site, title: "Refunds", slug: "refunds", body: "Refunds take 14 days."),
      draft:
        article!(site, title: "Refund draft", slug: "draft", body: "refunds", published: false),
      private:
        article!(site,
          title: "My refund notes",
          slug: "mine",
          body: "My refunds list.",
          author_id: author.id,
          private: true
        ),
      shipping:
        article!(site, title: "Shipping", slug: "shipping", body: "Parcels leave on Monday.")
    }

    memory = linked_memory!(site, "outside_notes.articles", actor: admin)
    %{author: author, memory: memory, reader: reader(site)} |> Map.merge(articles)
  end

  defp article!(site, attrs) do
    OutsideNotes.Article
    |> Ash.Changeset.for_create(:write, Map.new([site_id: site.id] ++ attrs),
      tenant: site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  test "a published article is found and cited; a draft never; a private one only by its author",
       ctx do
    assert sweep!(ctx.site) == 3
    ref = watch_telemetry([@search])
    site_id = ctx.site.id

    found =
      ctx.reader
      |> search("refunds")
      |> assert_found(ctx.refunds, within: 1)
      |> refute_found(ctx.draft)
      |> refute_found(ctx.private)
      |> refute_leaks(ctx.reader)

    assert %{
             mode: :words,
             hits: [%{source: "outside_notes.articles", cite: %{address: "/notes/refunds"}}]
           } =
             found

    assert_received {@search, ^ref, %{}, %{site_id: ^site_id, mode: :words}}

    ctx.author
    |> search("refunds")
    |> assert_found(ctx.refunds)
    |> assert_found(ctx.private)
    |> refute_leaks(ctx.author)
  end

  test "with its embedder live, a search runs both arms and finds by the meaning arm too", ctx do
    ref = watch_telemetry([@embed])
    space = space!(ctx.site, "outside_notes.hashed")
    assert space.model == "hashed-64"
    sweep!(ctx.site)
    embed!(ctx.site)

    assert_received {@embed, ^ref, %{count: 3},
                     %{embedder: "outside_notes.hashed", purpose: :document, outcome: :ok}}

    found = ctx.reader |> search("parcels") |> assert_found(ctx.shipping, within: 1)
    assert found.mode == :hybrid and "meaning" in found.arms
    assert [%{share: %{meaning: meaning}} | _rest] = found.hits
    assert meaning > 0
  end

  test "its reranker orders the hits, and a search may still skip it", ctx do
    article!(ctx.site,
      title: "Refunds and money",
      slug: "money",
      body: "When the money of a refund comes back."
    )

    sweep!(ctx.site)
    :ok = reranker!(ctx.site, "outside_notes.overlap")
    ref = watch_telemetry([@rerank])
    site_id = ctx.site.id

    ranked = search(ctx.reader, "refund money back", limit: 2)
    assert ranked.reranked
    assert [%{cite: %{address: "/notes/money"}} | _rest] = ranked.hits
    assert_received {@rerank, ^ref, %{count: 2}, %{site_id: ^site_id, outcome: :ok}}

    refute search(ctx.reader, "refund money back", rerank: false).reranked
  end

  test "its capture keeps an article as a note of the person who asked", ctx do
    capture = capture!("outside_notes.keep", %{slug: "refunds"}, ctx.admin)
    assert capture.state == :asking

    assert {:error, sentence} = capture!("outside_notes.keep", %{}, ctx.admin)
    assert sentence =~ "slug"
  end

  test "its glossary tags a note's item, and its titles arm joins search", ctx do
    :ok = plug_in("knowledge:enrichers", OutsideNotes.Knowledge.Enrichers)
    :ok = plug_in("knowledge:retrievers", OutsideNotes.Knowledge.Retrievers)
    {:ok, memory} = MishkaAutomation.Knowledge.site_memory(ctx.site.id)

    note =
      note!(memory,
        title: "Refund desk",
        text: "Every refund needs its invoice.",
        actor: ctx.admin
      )

    index!(ctx.site)

    assert Enum.sort(item(note).tags) == ["invoice", "refund"]

    found = ctx.reader |> search("refund desk") |> assert_found(note, within: 1)
    assert "outside_notes.titles" in found.arms
  end

  test "the eval cases it ships run on the site's suite and pass", ctx do
    :ok = plug_in("knowledge:eval:cases", OutsideNotes.Knowledge.EvalCases)
    sweep!(ctx.site)

    run = ctx.site |> suite!(ctx.admin) |> run!()
    assert_case(run, "outside_notes: refund time", passed: true, rank: 1)
  end
end
