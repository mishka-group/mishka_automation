# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Embedder.ReqLlmTest do
  @moduledoc """
  The core embedder `req_llm` (#236): its models, sizes and prices from llm_db, the key from a
  site connection sent only to the connection's address, the purpose sent where the provider
  has a word for it, a "slow down" as a snooze, and a local model refused inside the network
  unless the host allows it. Every call goes to a `Req.Test` stub (config/test.exs), the
  answers in the shape the providers' APIs answer.
  """

  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Knowledge.Embedder
  alias MishkaAutomation.Knowledge.Embedder.ReqLlm

  @stub ReqLlm
  # The connection's address: a documentation address (RFC 5737), so its check needs no DNS.
  @provider "https://203.0.113.10/v1"

  setup :automation_site

  setup %{site: site, admin: admin} do
    MishkaAutomation.create_connection!(
      %{name: "OpenAI", kind: "api_key", base_url: @provider, secret: "sk-test-embeddings"},
      actor: admin,
      tenant: site.id
    )

    :ok
  end

  defp space(site, model, settings \\ %{"connection" => "OpenAI"}, dimensions \\ nil),
    do: %{
      site_id: site.id,
      embedder: "req_llm",
      model: model,
      settings: settings,
      dimensions: dimensions
    }

  defp answer(conn, count) do
    {:ok, body, conn} = Plug.Conn.read_body(conn)

    send(
      self(),
      {:asked, conn.host, Plug.Conn.get_req_header(conn, "authorization"), JSON.decode!(body)}
    )

    Req.Test.json(conn, %{
      "object" => "list",
      "data" =>
        for(
          at <- 0..(count - 1),
          do: %{"object" => "embedding", "index" => at, "embedding" => [0.1 * at, 0.2, 0.3]}
        ),
      "model" => "text-embedding-3-small",
      "usage" => %{"prompt_tokens" => 12, "total_tokens" => 12}
    })
  end

  test "lists embedding models with their sizes and prices from llm_db" do
    models = ReqLlm.models(%{})

    assert %{dimensions: 1536, price: price} =
             Enum.find(models, &(&1.id == "openai:text-embedding-3-small"))

    assert price > 0
    assert Enum.all?(models, &(&1.max_batch >= 1 and &1.max_tokens >= 1))

    assert {:ok, %{dimensions: nil, price: 0}} =
             Embedder.model(ReqLlm, %{}, "ollama:nomic-embed-text")

    assert :error = Embedder.model(ReqLlm, %{}, "openai:gpt-4o")
    MishkaAutomation.Test.KnowledgeEmbedderCase.named!(ReqLlm, %{"connection" => "OpenAI"})
  end

  test "embeds with the connection's key, and keeps the tokens", %{site: site} do
    Req.Test.stub(@stub, &answer(&1, 2))

    assert {:ok, %{vectors: [[+0.0, 0.2, 0.3], [0.1, 0.2, 0.3]], tokens: 12, cost: cost}} =
             Embedder.embed(
               ReqLlm,
               ["refunds", "shipping"],
               :document,
               space(site, "openai:text-embedding-3-small")
             )

    {:ok, %{price: price}} = Embedder.model(ReqLlm, %{}, "openai:text-embedding-3-small")
    assert_in_delta cost, 12 * price / 1_000_000, 1.0e-12
    assert cost > 0

    assert_received {:asked, "203.0.113.10", ["Bearer sk-test-embeddings"],
                     %{"input" => ["refunds", "shipping"]}}
  end

  test "sends the purpose to Google as its task type", %{site: site} do
    Req.Test.stub(@stub, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(self(), {:asked, JSON.decode!(body)})

      Req.Test.json(conn, %{"embeddings" => [%{"values" => [0.1, 0.2, 0.3]}]})
    end)

    {:ok, model} = Embedder.model(ReqLlm, %{}, "google:gemini-embedding-001")

    Embedder.embed(ReqLlm, ["how long"], :query, space(site, model.id))
    assert_received {:asked, body}
    assert inspect(body) =~ "RETRIEVAL_QUERY"
  end

  test "a provider's slow down is a snooze, and a refused key a sentence", %{site: site} do
    Req.Test.stub(
      @stub,
      &(&1
        |> Plug.Conn.put_status(429)
        |> Req.Test.json(%{"error" => %{"message" => "Rate limit"}}))
    )

    space = space(site, "openai:text-embedding-3-small")

    assert {:snooze, 30} = Embedder.embed(ReqLlm, ["refunds"], :document, space)

    Req.Test.stub(
      @stub,
      &(&1 |> Plug.Conn.put_status(401) |> Req.Test.json(%{"error" => %{"message" => "Bad key"}}))
    )

    assert {:error, "The provider refused the key."} =
             Embedder.embed(ReqLlm, ["refunds"], :document, space)
  end

  test "Google's rate limit snoozes the batch, and its answer with no usage counts no tokens", %{
    site: site
  } do
    space = space(site, "google:gemini-embedding-001")

    Req.Test.stub(
      @stub,
      &(&1
        |> Plug.Conn.put_status(429)
        |> Req.Test.json(%{
          "error" => %{
            "code" => 429,
            "message" => "Quota exceeded",
            "status" => "RESOURCE_EXHAUSTED"
          }
        }))
    )

    assert {:snooze, 30} = Embedder.embed(ReqLlm, ["refunds"], :document, space)

    Req.Test.stub(@stub, &Req.Test.json(&1, %{"embeddings" => [%{"values" => [0.1, 0.2, 0.3]}]}))

    assert {:ok, %{tokens: 0, cost: nil}} =
             Embedder.embed(ReqLlm, ["refunds"], :document, space)
  end

  test "a provider's refusal keeps its status and own message, with the key cut out", %{
    site: site
  } do
    Req.Test.stub(
      @stub,
      &(&1
        |> Plug.Conn.put_status(400)
        |> Req.Test.json(%{
          "error" => %{
            "code" => 400,
            "message" => "API key sk-test-embeddings not valid. Please pass a valid API key.",
            "status" => "INVALID_ARGUMENT"
          }
        }))
    )

    assert {:error, sentence} =
             Embedder.embed(
               ReqLlm,
               ["refunds"],
               :document,
               space(site, "openai:text-embedding-3-small")
             )

    assert unmarked(sentence) =~ "The provider answered 400: API key [key] not valid."
    refute sentence =~ "sk-test-embeddings"
  end

  test "a provider that does not answer in time is a sentence that says so", %{site: site} do
    Req.Test.stub(@stub, &Req.Test.transport_error(&1, :timeout))

    assert {:error, sentence} =
             Embedder.embed(
               ReqLlm,
               ["refunds"],
               :document,
               space(site, "openai:text-embedding-3-small")
             )

    assert unmarked(sentence) == "The provider did not answer within 30 seconds."
  end

  test "a missing or paused connection is a sentence, and no call is made", %{site: site} do
    assert {:error, sentence} =
             Embedder.embed(
               ReqLlm,
               ["refunds"],
               :document,
               space(site, "openai:text-embedding-3-small", %{"connection" => "Gone"})
             )

    assert sentence =~ "Gone"

    assert {:error, _pick} =
             Embedder.embed(
               ReqLlm,
               ["refunds"],
               :document,
               space(site, "openai:text-embedding-3-small", %{})
             )

    refute_received {:asked, _host, _key, _body}
  end

  test "a local model inside the network is refused unless the host allows it", %{
    site: site,
    admin: admin
  } do
    MishkaAutomation.create_connection!(
      %{
        name: "Ollama",
        kind: "api_key",
        base_url: "http://127.0.0.1:11434/v1",
        secret: "ollama-on-this-box"
      },
      actor: admin,
      tenant: site.id
    )

    Req.Test.stub(@stub, &answer(&1, 1))
    space = space(site, "ollama:nomic-embed-text", %{"connection" => "Ollama"})

    assert {:error, sentence} = Embedder.embed(ReqLlm, ["refunds"], :document, space)
    assert sentence =~ "inside this network"

    assert {:error, _needs} =
             Embedder.embed(ReqLlm, ["refunds"], :document, %{space | settings: %{}})

    refute_received {:asked, _host, _key, _body}
  end
end

defmodule MishkaAutomation.Knowledge.Embedder.StubContractTest do
  @moduledoc "The test kit's embedder against the test kit's embedder contract."
  use MishkaAutomation.Test.KnowledgeEmbedderCase,
    module: MishkaAutomation.Test.KnowledgeStubEmbedder,
    settings: %{"concepts" => [["refund"], ["shipping"]]}
end
