# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.EmbeddingTest do
  @moduledoc """
  Embeddings and hybrid search (#236), on the test embedder
  (`MishkaAutomation.Test.KnowledgeStubEmbedder`), with no provider called: a note found by a
  question that shares no word with it, a piece not embedded yet found by its words, a site with
  no embedder searching by words, a "slow down" snoozing a batch that then embeds once, an edit
  of one paragraph embedding one piece, and a change of model with no moment search answers
  from no space.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge

  require Ash.Query

  alias MishkaAutomation.{Knowledge, KnowledgeSpace, KnowledgeVector}
  alias MishkaAutomation.Knowledge.{Embedder, Embedding, Reader, Spaces}
  alias MishkaAutomation.Test.KnowledgeStubEmbedder

  @concepts [["refund", "money back", "reimburse"], ["shipping", "delivery", "parcel"]]

  @text """
  # Refund policy

  Refunds take fourteen days from the day the desk hears of them.

  ## Who signs

  The desk signs a refund under one hundred; the owner signs the rest.

  ## Late refunds

  A refund later than thirty days is paid by hand, with a note to the buyer.
  """

  setup :automation_site

  setup %{site: site} do
    {:ok, memory} = Knowledge.site_memory(site.id)
    %{memory: memory}
  end

  defp vectors(space) do
    KnowledgeVector
    |> Ash.Query.filter(space_id == ^space.id)
    |> Ash.read!(tenant: space.site_id, authorize?: false)
  end

  defp space(space),
    do: Ash.get!(KnowledgeSpace, space.id, tenant: space.site_id, authorize?: false)

  # The space's own `pieces` and `embedded` against the site's pieces and the space's vectors.
  defp assert_counts(space, site) do
    pieces = Ash.count!(MishkaAutomation.KnowledgePiece, tenant: site.id, authorize?: false)
    space = space(space)
    assert space.pieces == pieces
    assert space.embedded == length(vectors(space)) and space.embedded == pieces
    space
  end

  # The embed jobs an index job queued itself, with no wake of the test's own.
  defp drain_embed,
    do: Oban.drain_queue(queue: :knowledge_embed, with_safety: false, with_recursion: true)

  # The lines `run` logs about `space`, the ones that are no warning too.
  defp told(space, run) do
    Logger.put_module_level(Embedding, :info)
    on_exit(fn -> Logger.delete_module_level(Embedding) end)

    run
    |> ExUnit.CaptureLog.capture_log()
    |> String.split("\n")
    |> Enum.filter(&(&1 =~ space.id))
  end

  defp watch_embed, do: watch_telemetry([Embedder.span_event() ++ [:stop]])

  defp embedded(ref, purpose) do
    assert_received {[:mishka_cms, :automation_knowledge, :embed, :stop], ^ref, measurements,
                     %{purpose: ^purpose} = metadata}

    Map.merge(measurements, metadata)
  end

  describe "hybrid search" do
    test "finds a note by a question that shares no word with it", ctx do
      stub_embedder(ctx.site, @concepts)

      note =
        note!(ctx.memory,
          title: "Refunds",
          text: "A refund takes fourteen days.",
          actor: ctx.admin
        )

      note!(ctx.memory, title: "Parcels", text: "Shipping leaves on Mondays.", actor: ctx.admin)
      index!(ctx.site)
      embed!(ctx.site)

      result = search(ctx.admin, "how do I get my money back")

      assert result.mode == :hybrid and result.arms == ["words", "meaning"]
      assert [%{note_id: id, share: %{words: +0.0, meaning: 1.0}} | _rest] = result.hits
      assert id == note.id
      refute_leaks(result, ctx.admin)
    end

    test "finds a piece not embedded yet by its words", ctx do
      stub_embedder(ctx.site, @concepts)
      note!(ctx.memory, title: "Refunds", text: "A refund takes fourteen days.", actor: ctx.admin)
      index!(ctx.site)
      embed!(ctx.site)

      late = note!(ctx.memory, title: "Late", text: "Parcels leave on Mondays.", actor: ctx.admin)
      index!(ctx.site)
      [piece] = pieces(late)

      assert Embedding.piece_states([{ctx.site.id, piece.id}]) == %{piece.id => :waiting}

      result = search(ctx.admin, "parcels mondays")
      assert_found(result, late)
      assert %{share: %{words: 1.0}} = Enum.find(result.hits, &(&1.note_id == late.id))

      embed!(ctx.site)
      assert Embedding.piece_states([{ctx.site.id, piece.id}]) == %{piece.id => :embedded}
    end

    test "a site with no embedder searches by words alone", ctx do
      note =
        note!(ctx.memory,
          title: "Refunds",
          text: "A refund takes fourteen days.",
          actor: ctx.admin
        )

      index!(ctx.site)
      [piece] = pieces(note)

      result = search(ctx.admin, "refund days")
      assert result.mode == :words and result.arms == ["words"]
      assert_found(result, note)
      assert Embedding.piece_states([{ctx.site.id, piece.id}]) == %{piece.id => :words}
      assert %{mode: :words, live: nil, building: nil, pieces: 1} = Embedding.status(ctx.site.id)
    end

    test "a question's vector is asked once a space and text", ctx do
      stub_embedder(ctx.site, @concepts)
      note!(ctx.memory, title: "Refunds", text: "A refund takes fourteen days.", actor: ctx.admin)
      index!(ctx.site)
      embed!(ctx.site)
      ref = watch_telemetry([Spaces.cached_event()])

      search(ctx.admin, "money back please")
      search(ctx.admin, "money back please")

      assert_received {_event, ^ref, %{count: 1}, %{hit: false, site_id: site_id}}
      assert_received {_event, ^ref, %{count: 1}, %{hit: true}}
      assert site_id == ctx.site.id
    end

    test "an embedder that fails on the question leaves search to its words", ctx do
      stub_embedder(ctx.site, @concepts)

      note =
        note!(ctx.memory,
          title: "Refunds",
          text: "A refund takes fourteen days.",
          actor: ctx.admin
        )

      index!(ctx.site)
      embed!(ctx.site)
      KnowledgeStubEmbedder.script([{:error, "The service is down."}])

      result = search(ctx.admin, "refund days unasked")
      assert result.arms == ["words"] and result.mode == :words
      assert_found(result, note)
    end
  end

  describe "the embed job" do
    test "embeds every piece in batches, and keeps its tokens and cost on the space", ctx do
      space = stub_embedder(ctx.site, @concepts)
      for at <- 1..3, do: note!(ctx.memory, title: "Note #{at}", text: @text, actor: ctx.admin)
      index!(ctx.site)
      count = Ash.count!(MishkaAutomation.KnowledgePiece, tenant: ctx.site.id, authorize?: false)
      ref = watch_embed()

      assert %{success: success, failure: 0} = embed!(ctx.site)
      assert success >= 1

      sizes = for _batch <- 1..div(count + 15, 16), do: embedded(ref, :document).count
      assert Enum.sum(sizes) == count and Enum.all?(sizes, &(&1 <= 16))

      space = space(space)
      assert space.embedded == count and length(vectors(space)) == count
      assert space.dimensions == 3 and space.tokens > 0
      assert Decimal.gt?(space.cost, 0)
      assert %{live: %{share: 100.0, waiting: 0}} = Embedding.status(ctx.site.id)
    end

    test "a provider's slow down snoozes the batch, which runs later and embeds once", ctx do
      space = stub_embedder(ctx.site, @concepts)
      note!(ctx.memory, title: "Refunds", text: @text, actor: ctx.admin)
      index!(ctx.site)
      KnowledgeStubEmbedder.script([{:snooze, 5}])
      ref = watch_embed()

      assert %{snoozed: 1} = embed!(ctx.site)
      assert %{outcome: :snoozed} = embedded(ref, :document)
      assert vectors(space) == []

      assert %{snoozed: 0, failure: 0} = embed!(ctx.site, with_scheduled: true)
      assert %{outcome: :ok, count: count} = embedded(ref, :document)
      refute_received {_event, ^ref, _measurements, %{purpose: :document}}
      assert length(vectors(space)) == count
    end

    test "an edit of one paragraph embeds one piece", ctx do
      space = stub_embedder(ctx.site, @concepts)
      note = note!(ctx.memory, title: "Refunds", text: @text, actor: ctx.admin)
      index!(ctx.site)
      embed!(ctx.site)
      before = vectors(space) |> MapSet.new(& &1.piece_id)
      assert MapSet.size(before) > 1

      note
      |> Ash.Changeset.for_update(:edit, %{text: String.replace(@text, "thirty", "forty")},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.update!()

      index!(ctx.site)
      ref = watch_embed()
      embed!(ctx.site)

      assert %{count: 1} = embedded(ref, :document)
      now = vectors(space) |> MapSet.new(& &1.piece_id)
      assert MapSet.size(now) == MapSet.size(before)
      assert MapSet.size(MapSet.difference(now, before)) == 1
    end

    test "a failure is tried five times, then kept on the space and logged once, as is its end",
         ctx do
      space = stub_embedder(ctx.site, @concepts)
      note!(ctx.memory, title: "Refunds", text: "A refund.", actor: ctx.admin)
      index!(ctx.site)
      why = "The provider answered 400: API key not valid."
      KnowledgeStubEmbedder.script(for _try <- 1..10, do: {:error, why})

      failing = fn ->
        told(space, fn ->
          assert %{failure: 4} = embed!(ctx.site, with_scheduled: true, with_safety: true)
          assert space(space).failure == why
        end)
      end

      assert [line] = failing.()
      assert line =~ "[warning] [Knowledge] Space #{space.id}"
      assert line =~ "does not embed; the space says why"
      refute line =~ "The provider answered"

      assert failing.() == [], "the same failure is no news"

      assert [line] = told(space, fn -> embed!(ctx.site) end)
      assert line =~ "[info] [Knowledge] Space #{space.id}" and line =~ "embeds again"
      assert %{failure: nil, embedded: 1} = space(space)
    end

    test "a model its embedder does not offer is looked for once a wake, not tried again", ctx do
      space = stub_embedder(ctx.site, @concepts)
      note!(ctx.memory, title: "Refunds", text: "A refund.", actor: ctx.admin)
      index!(ctx.site)
      Ash.Seed.update!(space, %{model: "gone"})
      Spaces.forget(ctx.site.id)
      ref = watch_embed()

      assert [line] = told(space, fn -> assert %{success: 1, failure: 0} = embed!(ctx.site) end)
      assert line =~ "does not embed; the space says why"
      assert space(space).failure == "Its embedder does not offer this model now."

      # No try waits, so nothing runs before the next wake, which looks once and says nothing new.
      assert %{success: 0} = Oban.drain_queue(queue: :knowledge_embed, with_scheduled: true)
      assert [] = told(space, fn -> assert %{success: 1, failure: 0} = embed!(ctx.site) end)
      refute_received {_event, ^ref, _measurements, %{purpose: :document}}

      Ash.Seed.update!(space(space), %{model: "concepts"})
      Spaces.forget(ctx.site.id)
      assert [line] = told(space, fn -> embed!(ctx.site) end)
      assert line =~ "embeds again"
      assert %{failure: nil, embedded: 1} = space(space)
    end

    test "a batch that waits logs nothing, and one that breaks logs its error once", ctx do
      space = stub_embedder(ctx.site, @concepts)
      note!(ctx.memory, title: "Refunds", text: "A refund.", actor: ctx.admin)
      index!(ctx.site)

      KnowledgeStubEmbedder.script([
        {:snooze, 5},
        # No column holds this count, so the batch breaks as its row is written.
        {:ok, %{vectors: [[1.0, 0.0, 0.0]], tokens: Integer.pow(10, 30), cost: nil}}
      ])

      log = fn ->
        ExUnit.CaptureLog.capture_log(fn ->
          embed!(ctx.site, with_scheduled: true, with_recursion: false, with_safety: true)
        end)
      end

      refute log.() =~ space.id
      assert [_before, broke] = String.split(log.(), "[error] [Knowledge] A batch of space ")
      assert broke =~ space.id
      assert vectors(space) == []
    end

    test "an answer with no tokens counts the pieces' tokens at the model's price", ctx do
      space = stub_embedder(ctx.site, @concepts)

      note =
        note!(ctx.memory,
          title: "Refunds",
          text: "A refund takes fourteen days.",
          actor: ctx.admin
        )

      index!(ctx.site)
      [piece] = pieces(note)
      assert piece.tokens > 0
      KnowledgeStubEmbedder.script([{:ok, %{vectors: [[1.0, 0.0, 0.0]], tokens: 0, cost: nil}}])

      embed!(ctx.site)

      space = space(space)
      sent = piece |> Embedding.text(8000) |> MishkaAutomation.Knowledge.Tokens.estimate()
      assert sent > piece.tokens
      assert space.embedded == 1 and space.tokens == sent
      assert Decimal.equal?(space.cost, Decimal.from_float(sent / 1_000_000))
    end

    test "the space's counts follow the pieces as an edit, an archive and a bring back change them",
         ctx do
      space = stub_embedder(ctx.site, @concepts)
      note = note!(ctx.memory, title: "Refunds", text: @text, actor: ctx.admin)
      note!(ctx.memory, title: "Shipping", text: "Parcels leave in two days.", actor: ctx.admin)
      index!(ctx.site)
      embed!(ctx.site)
      assert_counts(space, ctx.site)

      note
      |> Ash.Changeset.for_update(:edit, %{text: String.replace(@text, "thirty", "forty")},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.update!()

      index!(ctx.site)
      embed!(ctx.site)
      assert_counts(space, ctx.site)

      Ash.destroy!(note, action: :archive, actor: ctx.admin, tenant: ctx.site.id)
      index!(ctx.site)
      drain_embed()
      assert %{pieces: 1, embedded: 1} = assert_counts(space, ctx.site)

      MishkaAutomation.KnowledgeNote
      |> Ash.Query.for_read(:with_archived, %{id: note.id},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.read_one!()
      |> Ash.Changeset.for_update(:bring_back, %{}, actor: ctx.admin, tenant: ctx.site.id)
      |> Ash.update!()

      index!(ctx.site)
      drain_embed()
      assert_counts(space, ctx.site)
      assert %{live: %{share: 100.0, waiting: 0}} = Embedding.status(ctx.site.id)
    end

    test "an embed job that runs past its timeout is ended, to be tried again" do
      assert MishkaAutomation.Knowledge.Workers.Embed.timeout(%Oban.Job{}) == 120_000
      assert Embedding.settings().job_timeout == 120_000
    end
  end

  describe "a change of model" do
    test "search answers from the old space until the new one is whole, then from it", ctx do
      old = stub_embedder(ctx.site, @concepts)
      note = note!(ctx.memory, title: "Refunds", text: @text, actor: ctx.admin)
      index!(ctx.site)
      embed!(ctx.site)
      {:ok, reader} = Reader.new(ctx.admin)
      question = "where is my money back"

      new = stub_embedder(ctx.site, @concepts, model: "concepts.v2")
      assert new.state == :building and space(old).state == :live

      assert %{live: %{space: %{id: live_id}}, building: %{share: +0.0}} =
               Embedding.status(ctx.site.id)

      assert live_id == old.id
      during = search(reader, question)
      assert during.mode == :hybrid
      assert_found(during, note)

      ref = watch_telemetry([Embedding.swapped_event(), Embedder.span_event() ++ [:stop]])
      embed!(ctx.site)

      assert_received {[:mishka_cms, :automation_knowledge, :space, :swapped], ^ref, %{count: 1},
                       %{space_id: space_id, retired: [retired]}}

      assert {space_id, retired} == {new.id, old.id}
      assert %{state: :live} = space(new)
      assert %{state: :retired, retired_at: %DateTime{}} = space(old)

      after_swap = search(reader, question)
      assert after_swap.mode == :hybrid
      assert_found(after_swap, note)

      assert_received {[:mishka_cms, :automation_knowledge, :embed, :stop], ^ref, _measurements,
                       %{purpose: :query, model: "concepts.v2"}}

      assert vectors(old) != []

      AshOban.Test.schedule_and_run_triggers({KnowledgeSpace, :purge},
        queue: :knowledge_embed,
        with_safety: false,
        with_scheduled: true
      )

      assert vectors(old) == []
      assert %{purged_at: %DateTime{}} = space(old)
    end

    test "the same model again is refused, and a new start retires the one building", ctx do
      stub_embedder(ctx.site, @concepts)

      assert {:error, %Ash.Error.Invalid{}} =
               KnowledgeSpace
               |> Ash.Changeset.for_create(
                 :start,
                 %{
                   embedder: "test.stub",
                   model: "concepts",
                   settings: %{"concepts" => @concepts}
                 },
                 tenant: ctx.site.id,
                 authorize?: false
               )
               |> Ash.create()

      first = stub_embedder(ctx.site, @concepts, model: "concepts.v2")
      second = stub_embedder(ctx.site, [["refund"]], model: "concepts.v2")

      assert space(first).state == :retired
      assert space(second).state == :building
    end

    test "turning off retires the live space, and search goes back to words", ctx do
      space = stub_embedder(ctx.site, @concepts)
      note!(ctx.memory, title: "Refunds", text: "A refund.", actor: ctx.admin)
      index!(ctx.site)
      embed!(ctx.site)

      space
      |> Ash.Changeset.for_update(:turn_off, %{}, actor: ctx.admin, tenant: ctx.site.id)
      |> Ash.update!()

      assert search(ctx.admin, "refund").mode == :words
    end
  end

  describe "before a start" do
    test "the estimate counts the pieces, their tokens and the cost from the price", ctx do
      note!(ctx.memory, title: "Refunds", text: @text, actor: ctx.admin)
      index!(ctx.site)

      assert {{:ok, %{dimensions: 3, indexed?: false} = estimate}, [_one_read]} =
               queries(fn ->
                 Embedding.estimate(ctx.site.id, "test.stub", "concepts", %{
                   "concepts" => @concepts
                 })
               end)

      # What the model reads: the title and the headings with each piece.
      {count, bytes} =
        MishkaAutomation.KnowledgePiece
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)
        |> Enum.reduce({0, 0}, fn piece, {count, bytes} ->
          {count + 1, bytes + (piece |> Embedding.text(8000) |> byte_size())}
        end)

      assert estimate.pieces == count and count > 1
      assert_in_delta estimate.tokens, bytes / 4, count * 2
      assert estimate.tokens_most > estimate.tokens
      assert_in_delta estimate.cost, estimate.tokens / 1_000_000, 1.0e-9
      assert_in_delta estimate.cost_most, estimate.tokens_most / 1_000_000, 1.0e-9
      assert {:error, _sentence} = Embedding.estimate(ctx.site.id, "not.installed", "x")
    end
  end
end
