# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Reranker.ReqLlmTest do
  @moduledoc """
  The core reranker `req_llm` (#243, #271) on a site's model provider: a provider at Cohere's
  address offers Cohere's rerank models from `llm_db`; `ReqLLM.rerank/2` goes to the root of that
  address with the provider's keys in order; and a refused key or a failure is a sentence. Every
  call goes to a `Req.Test` stub (config/test.exs), the answers in the shape Cohere's rerank API
  answers.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge, only: [on_provider!: 2]

  alias MishkaAutomation.Knowledge.Reranker
  alias MishkaAutomation.Knowledge.Reranker.ReqLlm

  @stub ReqLlm
  @address "https://api.cohere.ai/compatibility/v1"

  setup :automation_site

  setup %{site: site, admin: admin} do
    on_provider!(site,
      actor: admin,
      kind: "openai_compatible",
      name: "Cohere",
      base_url: @address,
      keys: ["co-test-refused", {"co-test-rerank", :spare}]
    )

    [model | _rest] = ReqLlm.models(context(site))
    %{model: model.id}
  end

  defp context(site), do: %{site_id: site.id, settings: %{"provider" => "cohere"}}

  test "a provider at Cohere's address offers its rerank models, and no other does", ctx do
    on_provider!(ctx.site, actor: ctx.admin, kind: "openai", keys: ["sk-test-openai"])
    assert [%{key: "cohere", label: "Cohere", any?: false}] = ReqLlm.offers(ctx.site.id)

    models = ReqLlm.models(context(ctx.site))
    assert models != [] and Enum.all?(models, &(&1.id =~ "rerank"))
    assert {:ok, %{id: id}} = Reranker.model(ReqLlm, context(ctx.site), ctx.model)
    assert id == ctx.model
    assert ReqLlm.models(%{site_id: ctx.site.id, settings: %{}}) == []
  end

  test "reranks at the root of the provider's address with its next key when one is refused",
       ctx do
    Req.Test.stub(@stub, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)

      [key] = Plug.Conn.get_req_header(conn, "authorization")
      send(self(), {:asked, conn.host, conn.request_path, key, JSON.decode!(body)})

      case key do
        "Bearer co-test-refused" ->
          conn |> Plug.Conn.put_status(401) |> Req.Test.json(%{"message" => "invalid api token"})

        "Bearer co-test-rerank" ->
          Req.Test.json(conn, %{
            "id" => "rerank-1",
            "results" => [
              %{"index" => 2, "relevance_score" => 0.9},
              %{"index" => 0, "relevance_score" => 0.4},
              %{"index" => 1, "relevance_score" => 0.1}
            ],
            "meta" => %{"billed_units" => %{"search_units" => 1}}
          })
      end
    end)

    assert {:ok, [%{index: 2, score: 0.9}, %{index: 0}, %{index: 1}]} =
             ReqLlm.rerank("how long", ["a", "b", "c"], %{model: ctx.model}, context(ctx.site))

    assert_received {:asked, "api.cohere.ai", "/v2/rerank", "Bearer co-test-refused", _body}

    assert_received {:asked, "api.cohere.ai", "/v2/rerank", "Bearer co-test-rerank",
                     %{"query" => "how long", "documents" => ["a", "b", "c"]}}

    picked = %{
      module: ReqLlm,
      key: "req_llm",
      model: ctx.model,
      settings: context(ctx.site).settings
    }

    assert {[2, 0, 1], :ok} = Reranker.order(picked, "how long", ["a", "b", "c"], ctx.site.id)
  end

  test "refused keys, a slow down and no provider are sentences, and keep the fused order", ctx do
    Req.Test.stub(
      @stub,
      &(&1 |> Plug.Conn.put_status(401) |> Req.Test.json(%{"message" => "invalid api token"}))
    )

    assert {:error, "The provider refused the key."} =
             ReqLlm.rerank("q", ["a", "b"], %{model: ctx.model}, context(ctx.site))

    assert {:error, none} =
             ReqLlm.rerank("q", ["a"], %{model: ctx.model}, %{site_id: ctx.site.id, settings: %{}})

    assert unmarked(none) ==
             ~s(No model provider of this site is picked for it yet. Pick one, and its model, under "Reranker".)

    Req.Test.stub(
      @stub,
      &(&1 |> Plug.Conn.put_status(429) |> Req.Test.json(%{"message" => "slow down"}))
    )

    assert {:error, "The provider asked to slow down."} =
             ReqLlm.rerank("q", ["a", "b"], %{model: ctx.model}, context(ctx.site))

    picked = %{
      module: ReqLlm,
      key: "req_llm",
      model: ctx.model,
      settings: context(ctx.site).settings
    }

    assert {[0, 1], {:failed, _why}} = Reranker.order(picked, "q", ["a", "b"], ctx.site.id)
  end
end
