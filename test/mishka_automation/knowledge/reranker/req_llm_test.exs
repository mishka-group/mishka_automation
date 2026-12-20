# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Reranker.ReqLlmTest do
  @moduledoc """
  The core reranker `req_llm` (#243): its models from llm_db, `ReqLLM.rerank/2` with the key of a
  site connection, sent only to the connection's address, and a refused key or a failure as a
  sentence. Every call goes to a `Req.Test` stub (config/test.exs), the answers in the shape
  Cohere's rerank API answers.
  """

  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Knowledge.Reranker
  alias MishkaAutomation.Knowledge.Reranker.ReqLlm

  @stub ReqLlm
  # The connection's address: a documentation address (RFC 5737), so its check needs no DNS.
  @provider "https://203.0.113.11"

  setup :automation_site

  setup %{site: site, admin: admin} do
    MishkaAutomation.create_connection!(
      %{name: "Cohere", kind: "api_key", base_url: @provider, secret: "co-test-rerank"},
      actor: admin,
      tenant: site.id
    )

    [model | _rest] = ReqLlm.models(%{})
    %{model: model.id}
  end

  defp context(site), do: %{site_id: site.id, settings: %{"connection" => "Cohere"}}

  test "lists rerank models from llm_db, and meets the reranker contract", %{model: model} do
    models = ReqLlm.models(%{})
    assert models != [] and Enum.all?(models, &String.contains?(&1.id, ":"))
    MishkaAutomation.Test.KnowledgeRerankerCase.assert_named(ReqLlm, model, %{})
  end

  test "reranks with the connection's key at its address, best first", ctx do
    Req.Test.stub(@stub, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)

      send(
        self(),
        {:asked, conn.host, Plug.Conn.get_req_header(conn, "authorization"), JSON.decode!(body)}
      )

      Req.Test.json(conn, %{
        "id" => "rerank-1",
        "results" => [
          %{"index" => 2, "relevance_score" => 0.9},
          %{"index" => 0, "relevance_score" => 0.4},
          %{"index" => 1, "relevance_score" => 0.1}
        ],
        "meta" => %{"billed_units" => %{"search_units" => 1}}
      })
    end)

    assert {:ok, [%{index: 2, score: 0.9}, %{index: 0}, %{index: 1}]} =
             ReqLlm.rerank("how long", ["a", "b", "c"], %{model: ctx.model}, context(ctx.site))

    assert_received {:asked, "203.0.113.11", ["Bearer co-test-rerank"],
                     %{"query" => "how long", "documents" => ["a", "b", "c"]}}

    picked = %{
      module: ReqLlm,
      key: "req_llm",
      model: ctx.model,
      settings: context(ctx.site).settings
    }

    assert {[2, 0, 1], :ok} = Reranker.order(picked, "how long", ["a", "b", "c"], ctx.site.id)
  end

  test "a refused key and a missing connection are sentences, and keep the fused order", ctx do
    Req.Test.stub(
      @stub,
      &(&1 |> Plug.Conn.put_status(401) |> Req.Test.json(%{"message" => "invalid api token"}))
    )

    assert {:error, "The provider refused the key."} =
             ReqLlm.rerank("q", ["a", "b"], %{model: ctx.model}, context(ctx.site))

    assert {:error, _sentence} =
             ReqLlm.rerank("q", ["a"], %{model: ctx.model}, %{site_id: ctx.site.id, settings: %{}})

    picked = %{
      module: ReqLlm,
      key: "req_llm",
      model: ctx.model,
      settings: context(ctx.site).settings
    }

    assert {[0, 1], :failed} = Reranker.order(picked, "q", ["a", "b"], ctx.site.id)
  end
end
