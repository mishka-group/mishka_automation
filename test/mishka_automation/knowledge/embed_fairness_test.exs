# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.EmbedFairnessTest do
  @moduledoc """
  The embed queue's fairness at scale (#245): a job is one batch of one site, and the next is
  queued only once it commits, so a site importing many pieces takes one turn at a time and a
  small site that wakes meanwhile has its first batch embedded after at most the one job that was
  running. Batches of two stand for the 64 of a real import: the order of the jobs is what is
  held, and it does not depend on the size of a batch.
  """

  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.{Knowledge, KnowledgeSpace}
  alias MishkaAutomation.Knowledge.{Embedder, Embedding, Spaces}

  @concepts [["refund", "money back"], ["shipping", "delivery"]]

  setup do
    before = Application.get_env(:mishka_automation, Embedding)
    Application.put_env(:mishka_automation, Embedding, batch: 2)

    on_exit(fn ->
      if before,
        do: Application.put_env(:mishka_automation, Embedding, before),
        else: Application.delete_env(:mishka_automation, Embedding)
    end)
  end

  # A site with `count` notes of one piece each, indexed; with `embedder?`, its space started
  # first, so the index job wakes it.
  defp site_with_notes!(count, embedder?) do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    {:ok, memory} = Knowledge.site_memory(site.id)
    space = if embedder?, do: stub_embedder(site, @concepts)

    for at <- 1..count,
        do: note!(memory, title: "Refund #{at}", text: "Refund #{at} takes days.", actor: admin)

    index!(site)
    %{site: site, space: space}
  end

  test "a small site that wakes while a large one imports is embedded after one job of it" do
    large = site_with_notes!(12, true)
    small = site_with_notes!(2, false)
    test = self()
    woken = :atomics.new(1, [])
    started = :ets.new(:started, [:public])

    # The small site starts its embedder while the large site's first batch is embedding: its
    # first job is queued in the middle of that job.
    :telemetry.attach(
      "fairness-#{inspect(test)}",
      Embedder.span_event() ++ [:stop],
      fn _event, _measurements, _metadata, _config ->
        if :atomics.add_get(woken, 1, 1) == 1 do
          :ets.insert(started, {:space, started!(small.site).id})
          Embedding.wake(small.site.id)
        end
      end,
      nil
    )

    :telemetry.attach(
      "fairness-jobs-#{inspect(test)}",
      [:oban, :job, :stop],
      fn _event, _measurements, %{job: job}, _config ->
        send(test, {:embedded, get_in(job.args, ["primary_key", "id"])})
      end,
      nil
    )

    on_exit(fn ->
      :telemetry.detach("fairness-#{inspect(test)}")
      :telemetry.detach("fairness-jobs-#{inspect(test)}")
    end)

    Oban.drain_queue(queue: :knowledge_embed, with_safety: false, with_recursion: true)

    [{:space, small_space}] = :ets.lookup(started, :space)
    order = received([])
    assert Enum.count(order, &(&1 == large.space.id)) >= 6
    assert Enum.take(order, 2) == [large.space.id, small_space]
  end

  # The small site's live space, written as its start writes it, without the start's own hooks,
  # which would run inside the large site's job.
  defp started!(site) do
    space =
      Ash.Seed.seed!(KnowledgeSpace, %{
        site_id: site.id,
        embedder: "test.stub",
        model: "concepts",
        settings: %{"concepts" => @concepts},
        dimensions: length(@concepts) + 1,
        state: :live,
        live_at: DateTime.utc_now()
      })

    Spaces.forget(site.id)
    space
  end

  defp received(order) do
    receive do
      {:embedded, space_id} when is_binary(space_id) -> received([space_id | order])
      {:embedded, _other} -> received(order)
    after
      0 -> Enum.reverse(order)
    end
  end
end
