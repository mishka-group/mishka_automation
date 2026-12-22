# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.RerankTest do
  @moduledoc """
  A site's reranker in the one door of search (#243, `MishkaAutomation.Knowledge.Reranker`): off
  until a site picks one; once picked, its order wins over the fused one; a failed call keeps the
  fused order; it is handed only hits the reader may read; `rerank: false` answers the fused
  order; and Knowledge checks what it answers. On the test reranker
  (`MishkaAutomation.Test.KnowledgeStubReranker`), with no provider call.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.Knowledge
  alias MishkaAutomation.Knowledge.Reranker
  alias MishkaAutomation.Test.KnowledgeStubReranker

  setup :automation_site

  setup %{site: site, admin: admin} do
    {:ok, memory} = Knowledge.site_memory(site.id)

    # By words, "Fourteen" comes first: it holds every word of the question twice.
    first =
      note!(memory,
        title: "Fourteen",
        text: "Refunds refund take fourteen days. Refunds refund take fourteen days.",
        actor: admin
      )

    second = note!(memory, title: "Paid by hand", text: "A refund is paid by hand.", actor: admin)
    index!(site)
    %{first: first, second: second}
  end

  defp order(result), do: Enum.map(result.hits, & &1.note_id)

  test "no reranker is on until a site picks one", ctx do
    assert Reranker.site(ctx.site.id) == nil
    result = search(ctx.admin, "refunds refund take fourteen days")
    assert order(result) == [ctx.first.id, ctx.second.id]
    refute result.reranked
  end

  test "the reranker's order wins, and the span tells it, never the text", ctx do
    stub_reranker(ctx.site, prefer: ["by hand"])
    ref = watch_telemetry([Reranker.span_event() ++ [:stop]])

    result = search(ctx.admin, "refunds refund take fourteen days")
    assert order(result) == [ctx.second.id, ctx.first.id]
    assert result.reranked

    assert_received {_stop, ^ref, %{count: 2},
                     %{reranker: "test.stub", model: "prefer", outcome: :ok} = metadata}

    refute inspect(metadata) =~ "refund"
  end

  test "a failed call keeps the fused order", ctx do
    stub_reranker(ctx.site, prefer: ["by hand"])
    KnowledgeStubReranker.script([{:error, "Down."}])
    ref = watch_telemetry([Reranker.span_event() ++ [:stop]])

    result = search(ctx.admin, "refunds refund take fourteen days")
    assert order(result) == [ctx.first.id, ctx.second.id]
    assert_received {_stop, ^ref, %{count: 2}, %{outcome: :failed}}
  end

  test "rerank: false answers the fused order, as an eval's run without it does", ctx do
    stub_reranker(ctx.site, model: "reverse")

    assert order(search(ctx.admin, "refunds refund take fourteen days")) == [
             ctx.second.id,
             ctx.first.id
           ]

    result = search(ctx.admin, "refunds refund take fourteen days", rerank: false)
    assert order(result) == [ctx.first.id, ctx.second.id]
    refute result.reranked
  end

  test "it is handed only the hits the reader may read, and the limit is kept after it", ctx do
    owner = reader(ctx.site, permissions: ["admin:dashboard:automation:knowledge:write"])
    note!(nil, title: "Mine by hand", text: "My refund is paid by hand.", actor: owner)
    index!(ctx.site)
    stub_reranker(ctx.site, prefer: ["mine"])
    KnowledgeStubReranker.watch()

    result = search(ctx.admin, "refund paid hand", limit: 1)
    assert_received {:reranked, documents}
    assert length(documents) == 2
    refute Enum.any?(documents, &(&1 =~ "Mine"))
    assert [_one] = result.hits
  end

  test "Knowledge checks the order: a place named twice or not there is dropped, a missing one follows",
       ctx do
    ref = watch_telemetry([MishkaAutomation.Knowledge.Parser.dropped_event()])
    picked = %{module: KnowledgeStubReranker, key: "test.stub", model: "prefer", settings: %{}}

    KnowledgeStubReranker.script([{:ok, [%{index: 2}, %{index: 2}, %{index: 9}]}])
    assert {[2, 0, 1], :ok} = Reranker.order(picked, "q", ["a", "b", "c"], ctx.site.id)
    assert_received {_event, ^ref, %{count: 1}, %{what: :order}}

    KnowledgeStubReranker.script([:nonsense])
    assert {[0, 1], {:failed, _why}} = Reranker.order(picked, "q", ["a", "b"], ctx.site.id)
  end

  test "a person with the settings area picks and turns off the site's reranker", ctx do
    assert {:error, "No installed plugin reranks this way."} =
             Reranker.pick(ctx.admin, ctx.site.id, %{"reranker" => "nope", "model" => "x"})

    assert {:error, "The reranker does not offer this model."} =
             Reranker.pick(ctx.admin, ctx.site.id, %{"reranker" => "test.stub", "model" => "x"})

    assert :ok =
             Reranker.pick(ctx.admin, ctx.site.id, %{
               "reranker" => "test.stub",
               "model" => "reverse"
             })

    assert %{key: "test.stub", model: "reverse"} = Reranker.site(ctx.site.id)

    stranger = reader(ctx.site)

    assert {:error, "You may not change the search settings."} =
             Reranker.off(stranger, ctx.site.id)

    assert :ok = Reranker.off(ctx.admin, ctx.site.id)
    assert Reranker.site(ctx.site.id) == nil
  end
end

defmodule MishkaAutomation.Knowledge.StubRerankerCaseTest do
  @moduledoc "The test reranker meets the contract a developer's reranker is held to (#243)."
  use MishkaAutomation.Test.KnowledgeRerankerCase,
    module: MishkaAutomation.Test.KnowledgeStubReranker,
    model: "prefer",
    settings: %{"prefer" => ["fourteen"]}
end
