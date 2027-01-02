# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Embedder.ReqLlmTest do
  @moduledoc """
  The core embedder `req_llm` (#236, #271) on a site's model providers: the providers that can
  embed and their models, sizes and prices from `llm_db`; a call at the provider's address with its
  keys in order, inside its limits a minute; the purpose sent where the provider has a word for it;
  a "slow down" as a snooze; and every reason a provider cannot be used as a sentence, with no call
  made. Every call goes to a `Req.Test` stub (config/test.exs), the answers in the shape the
  providers' APIs answer.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge, only: [on_provider!: 2]

  alias MishkaAutomation.AI.Call
  alias MishkaAutomation.Knowledge.Embedder
  alias MishkaAutomation.Knowledge.Embedder.ReqLlm
  alias MishkaAutomation.{Model, ModelProvider}

  @stub ReqLlm
  # The provider's address: a documentation address (RFC 5737), so its check needs no DNS.
  @provider "https://93.184.215.10/v1"
  @small "text-embedding-3-small"

  setup :automation_site

  setup %{site: site, admin: admin} do
    openai =
      on_provider!(site,
        actor: admin,
        kind: "openai",
        base_url: @provider,
        keys: ["sk-test-embeddings"]
      )

    %{openai: openai}
  end

  defp space(site, model, settings \\ %{"provider" => "openai"}, dimensions \\ nil),
    do: %{
      site_id: site.id,
      embedder: "req_llm",
      model: model,
      settings: settings,
      dimensions: dimensions
    }

  defp answer(conn, count) do
    {:ok, body, conn} = Plug.Conn.read_body(conn)

    send(self(), {:path, conn.request_path})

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
      "model" => @small,
      "usage" => %{"prompt_tokens" => 12, "total_tokens" => 12}
    })
  end

  defp two_addresses!(ctx),
    do:
      on_provider!(ctx.site,
        actor: ctx.admin,
        kind: "openai_compatible",
        name: "Two addresses",
        wire: :anthropic,
        base_url: "https://93.184.215.30/anthropic",
        embeds_url: "https://93.184.215.30/openai/v1/",
        keys: ["sk-test-two"]
      )

  defp refuse(conn, status, message),
    do:
      conn
      |> Plug.Conn.put_status(status)
      |> Req.Test.json(%{"error" => %{"message" => message}})

  defp embed(space, texts \\ ["refunds"], purpose \\ :document),
    do: Embedder.embed(ReqLlm, texts, purpose, space)

  describe "what a site's providers offer" do
    test "the ones that can embed, each with its models, sizes and prices from llm_db", ctx do
      on_provider!(ctx.site, actor: ctx.admin, kind: "anthropic", keys: ["sk-test-anthropic"])
      on_provider!(ctx.site, actor: ctx.admin, kind: "google", keys: ["test-google"])

      on_provider!(ctx.site,
        actor: ctx.admin,
        kind: "local",
        name: "Our box",
        base_url: "https://93.184.215.20:11434/v1"
      )

      assert [
               %{key: "openai", any?: false, models: openai},
               %{key: "google", any?: false, models: google},
               %{key: "our-box", label: "Our box", any?: true, models: []}
             ] = ReqLlm.offers(ctx.site.id)

      assert %{dimensions: 1536, price_in: price} = Enum.find(openai, &(&1.id == @small))
      assert price > 0
      assert Enum.any?(google, &(&1.id == "gemini-embedding-001"))
      refute Enum.any?(openai, &(&1.id == "gpt-4o"))

      context = %{site_id: ctx.site.id, settings: %{"provider" => "openai"}}
      assert ReqLlm.models(context) != []
      assert ReqLlm.models(%{context | settings: %{}}) == []

      for model <- ReqLlm.models(context) do
        assert {:ok, %{id: id, max_batch: batch, max_tokens: tokens}} =
                 Embedder.model(ReqLlm, context, model.id)

        assert id == model.id and batch >= 1 and tokens >= 1
      end

      local = %{context | settings: %{"provider" => "our-box"}}

      assert {:ok, %{dimensions: nil, price: 0}} =
               Embedder.model(ReqLlm, local, "nomic-embed-text")
    end

    test "one that is off, has no key for unattended work, or is another site's is left out",
         ctx do
      other = create_site!()

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      on_provider!(other, actor: stranger, kind: "google", keys: ["test-google"])

      on_provider!(ctx.site, actor: ctx.admin, kind: "google", keys: [{"test-google", :attended}])
      assert [%{key: "openai"}] = ReqLlm.offers(ctx.site.id)
      assert [%{key: "google"}] = ReqLlm.offers(other.id)

      turn_off!(ctx.openai, ctx)
      assert ReqLlm.offers(ctx.site.id) == []
    end

    test "an address that speaks the OpenAI wire embeds with any id, the Anthropic wire with none",
         ctx do
      for {name, wire, any?} <- [{"Chat", :openai_chat, true}, {"Messages", :anthropic, false}] do
        on_provider!(ctx.site,
          actor: ctx.admin,
          kind: "openai_compatible",
          name: name,
          wire: wire,
          base_url: "https://93.184.215.30/v1",
          keys: ["sk-test-#{name}"]
        )

        assert Enum.any?(ReqLlm.offers(ctx.site.id), &(&1.label == name)) == any?
      end
    end

    test "a service on the Anthropic wire with an OpenAI address on its host embeds with nothing set",
         ctx do
      row =
        on_provider!(ctx.site,
          actor: ctx.admin,
          kind: "openai_compatible",
          name: "OpenCode Go",
          wire: :anthropic,
          base_url: "https://opencode.ai/inference/go/anthropic",
          keys: ["sk-test-go"]
        )

      assert %{any?: true, models: []} =
               ctx.site.id |> ReqLlm.offers() |> Enum.find(&(&1.key == row.slug))

      assert {:ok, %{found: %{model: %{base_url: "https://opencode.ai/inference/go/openai/v1"}}}} =
               ReqLlm.model(%{site_id: ctx.site.id, settings: %{"provider" => row.slug}}, @small)
    end
  end

  describe "a call" do
    test "goes to the provider's address with its key, and keeps the tokens", ctx do
      Req.Test.stub(@stub, &answer(&1, 2))
      space = space(ctx.site, @small)

      assert {:ok, %{vectors: [[+0.0, 0.2, 0.3], [0.1, 0.2, 0.3]], tokens: 12, cost: cost}} =
               embed(space, ["refunds", "shipping"])

      {:ok, %{price: price}} = Embedder.model(ReqLlm, space, @small)
      assert_in_delta cost, 12 * price / 1_000_000, 1.0e-12
      assert cost > 0

      assert_received {:asked, "93.184.215.10", ["Bearer sk-test-embeddings"],
                       %{"input" => ["refunds", "shipping"], "model" => @small}}
    end

    test "reads the provider, its keys and its model's row once, and nothing when it is handed them",
         ctx do
      Req.Test.stub(@stub, &answer(&1, 1))
      space = space(ctx.site, @small)

      {{:ok, model}, sources} = queries(fn -> Embedder.model(ReqLlm, space, @small) end)

      assert Enum.sort(sources) == [
               "mishka_automation_model_provider_keys",
               "mishka_automation_model_providers",
               "mishka_automation_models"
             ]

      {{:ok, _answer}, sources} =
        queries(fn -> Embedder.embed(ReqLlm, ["refunds"], :document, space, model) end)

      # Its provider is not read again: the gate's one read with no budget, the key it opens, its
      # usage row with its day's line, and the budgets its cost may have brought to their cap.
      assert Enum.reject(sources, &is_nil/1) == [
               "mishka_automation_budgets",
               "mishka_automation_connections",
               "mishka_automation_usages",
               "mishka_automation_usage_days",
               "mishka_automation_budgets"
             ]
    end

    test "tries the provider's keys in order: a refused one and one over its limit pass to the next",
         ctx do
      spare =
        on_provider!(ctx.site,
          actor: ctx.admin,
          kind: "openai",
          name: "Three keys",
          base_url: @provider,
          keys: [{"sk-test-spare", :spare}, "sk-test-refused", "sk-test-limited"]
        )

      ref = watch_telemetry([Call.key_refused_event()])

      Req.Test.stub(@stub, fn conn ->
        case Plug.Conn.get_req_header(conn, "authorization") do
          ["Bearer sk-test-refused"] -> refuse(conn, 401, "Bad key")
          ["Bearer sk-test-limited"] -> refuse(conn, 429, "Rate limit")
          ["Bearer sk-test-spare"] -> answer(conn, 1)
        end
      end)

      assert {:ok, %{tokens: 12}} =
               ctx.site |> space(@small, %{"provider" => spare.slug}) |> embed()

      site_id = ctx.site.id
      event = Call.key_refused_event()
      slug = spare.slug
      assert_received {^event, ^ref, _count, %{site_id: ^site_id, provider: ^slug, why: :refused}}
      assert_received {^event, ^ref, _count, %{site_id: ^site_id, provider: ^slug, why: :limit}}
      assert_received {:asked, _host, ["Bearer sk-test-spare"], _body}
    end

    test "never sends a key to another host than the one it was typed for", ctx do
      Req.Test.stub(@stub, &answer(&1, 1))

      ctx.openai
      |> Ash.Changeset.for_update(:update, %{base_url: "https://93.184.215.99/v1"},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.update!()

      assert {:error, _sentence} = ctx.site |> space(@small) |> embed()
      refute_received {:asked, _host, _key, _body}
    end

    test "goes to the address typed for embeddings, with the same key, at the price its list named",
         ctx do
      row = two_addresses!(ctx)
      Req.Test.stub(@stub, &answer(&1, 1))

      listed = %{"provider" => row.slug, "price_in" => 0.02, "context" => 8192}
      space = space(ctx.site, @small, listed)
      assert {:ok, %{price: 0.02, max_tokens: 8192}} = Embedder.model(ReqLlm, space, @small)
      assert {:ok, %{tokens: 12, cost: cost}} = embed(space)
      assert_in_delta cost, 12 * 0.02 / 1_000_000, 1.0e-12

      assert_received {:asked, "93.184.215.30", ["Bearer sk-test-two"], %{"model" => @small}}
      assert_received {:path, "/openai/v1/embeddings"}
    end

    test "asks a model with too large vectors for a size that is kept, and says when it has none",
         ctx do
      row = two_addresses!(ctx)
      test = self()

      Req.Test.stub(@stub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        asked = JSON.decode!(body)
        send(test, {:size, asked["dimensions"]})

        Req.Test.json(conn, %{
          "object" => "list",
          "data" => [
            %{
              "object" => "embedding",
              "index" => 0,
              "embedding" => List.duplicate(0.1, asked["dimensions"] || 4096)
            }
          ],
          "usage" => %{"prompt_tokens" => 3, "total_tokens" => 3}
        })
      end)

      plain = %{"provider" => row.slug}
      assert {:error, sentence} = ctx.site |> space("qwen3-embedding-8b", plain) |> embed()
      assert unmarked(sentence) =~ "answers with 4,096 numbers for a text, and at most 4,000 are"
      assert_received {:size, nil}

      sized = space(ctx.site, "qwen3-embedding-8b", Map.put(plain, "dimensions", 3072))
      assert {:ok, %{dimensions: 3072}} = Embedder.model(ReqLlm, sized, "qwen3-embedding-8b")
      assert {:ok, %{vectors: [vector]}} = embed(sized)
      assert length(vector) == 3072
      assert_received {:size, 3072}
    end

    test "never takes a key to an embeddings address of another host, nor after a redirect",
         ctx do
      row = two_addresses!(ctx)
      space = space(ctx.site, @small, %{"provider" => row.slug})
      test = self()

      Req.Test.stub(@stub, fn conn ->
        send(test, {:asked, conn.host})

        conn
        |> Plug.Conn.put_resp_header("location", "https://93.184.215.99/v1/embeddings")
        |> Plug.Conn.send_resp(307, "")
      end)

      assert {:error, _sentence} = embed(space)
      assert_received {:asked, "93.184.215.30"}
      refute_received {:asked, _another}

      # A row written past its own check: the rule that signs every call still holds.
      row
      |> Ash.Changeset.for_update(:update, %{}, actor: ctx.admin, tenant: ctx.site.id)
      |> Ash.Changeset.force_change_attribute(:embeds_url, "https://93.184.215.99/v1")
      |> Ash.update!()

      assert {:error, _sentence} = embed(space)
      refute_received {:asked, _host}
    end

    test "waits for the next minute when the provider is over its requests a minute", ctx do
      Req.Test.stub(@stub, &answer(&1, 1))

      provider =
        on_provider!(ctx.site,
          actor: ctx.admin,
          kind: "openai",
          name: "One a minute",
          base_url: @provider,
          keys: ["sk-test-once"],
          limits: %{"rpm" => 1}
        )

      space = space(ctx.site, @small, %{"provider" => provider.slug})
      results = for _call <- 1..3, do: embed(space)

      assert {:snooze, seconds} = List.last(results)
      assert seconds in 1..60
      assert Enum.count(results, &match?({:ok, _answer}, &1)) in 1..2
    end

    test "sends the purpose to Google as its task type", ctx do
      on_provider!(ctx.site, actor: ctx.admin, kind: "google", keys: ["test-google"])

      Req.Test.stub(@stub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(self(), {:asked, conn.request_path, JSON.decode!(body)})
        Req.Test.json(conn, %{"embeddings" => [%{"values" => [0.1, 0.2, 0.3]}]})
      end)

      space = space(ctx.site, "gemini-embedding-001", %{"provider" => "google"})
      assert {:ok, %{tokens: 3, cost: cost}} = embed(space, ["how long"], :query)
      assert cost > 0
      assert_received {:asked, path, body}
      assert path =~ "gemini-embedding-001"
      assert inspect(body) =~ "RETRIEVAL_QUERY"
    end

    test "to a server of the site goes with no key, by the model's own name", ctx do
      on_provider!(ctx.site,
        actor: ctx.admin,
        kind: "local",
        name: "Our box",
        base_url: "https://93.184.215.20/v1"
      )

      Req.Test.stub(@stub, &answer(&1, 1))

      assert {:ok, %{tokens: 12, cost: cost}} =
               ctx.site |> space("nomic-embed-text", %{"provider" => "our-box"}) |> embed()

      assert cost == 0
      assert_received {:asked, "93.184.215.20", _key, %{"model" => "nomic-embed-text"}}
    end

    test "inside the network is refused unless the host allows it", ctx do
      on_provider!(ctx.site,
        actor: ctx.admin,
        kind: "local",
        name: "Loopback",
        base_url: "http://127.0.0.1:11434/v1"
      )

      Req.Test.stub(@stub, &answer(&1, 1))

      assert {:error, sentence} =
               ctx.site |> space("nomic-embed-text", %{"provider" => "loopback"}) |> embed()

      assert sentence =~ "inside this network"
      refute_received {:asked, _host, _key, _body}
    end
  end

  describe "a failure" do
    test "a provider's slow down is a snooze, and a refused last key a sentence", ctx do
      space = space(ctx.site, @small)

      Req.Test.stub(@stub, &refuse(&1, 429, "Rate limit"))
      assert {:snooze, 30} = embed(space)

      Req.Test.stub(@stub, &refuse(&1, 503, "Busy"))
      assert {:snooze, 30} = embed(space)

      Req.Test.stub(@stub, &refuse(&1, 401, "Bad key"))
      assert {:error, "The provider refused the key."} = embed(space)
    end

    test "a provider's refusal keeps its status and own message, with the key cut out", ctx do
      Req.Test.stub(@stub, &refuse(&1, 400, "API key sk-test-embeddings not valid."))

      assert {:error, sentence} = ctx.site |> space(@small) |> embed()
      assert unmarked(sentence) =~ "The provider answered 400: API key [key] not valid."
      refute sentence =~ "sk-test-embeddings"
    end

    test "a connection that times out at once is not a provider that answered late", ctx do
      Req.Test.stub(@stub, &Req.Test.transport_error(&1, :timeout))
      assert {:error, sentence} = ctx.site |> space(@small) |> embed()
      # a slow machine adds how long it took ("after 1 second"); call_parts_test holds those words
      assert unmarked(sentence) =~ ~r/^The connection to the provider timed out\b/
    end

    test "a provider's own shorter time counts", ctx do
      provider =
        on_provider!(ctx.site,
          actor: ctx.admin,
          kind: "openai",
          name: "Quick",
          base_url: @provider,
          keys: ["sk-test-quick"],
          limits: %{"timeout" => 5}
        )

      # The provider takes its whole five seconds, then the client gives up.
      Req.Test.stub(@stub, fn conn ->
        Process.send_after(self(), :given_up, 5_000)

        receive do
          :given_up -> :ok
        end

        Req.Test.transport_error(conn, :timeout)
      end)

      assert {:error, sentence} =
               ctx.site |> space(@small, %{"provider" => provider.slug}) |> embed()

      assert unmarked(sentence) == "The provider did not answer within 5 seconds."
    end

    test "no provider named, one gone, one off and a model it lacks each say so, with no call",
         ctx do
      Req.Test.stub(@stub, &answer(&1, 1))

      said = fn model, settings ->
        {:error, sentence} = ctx.site |> space(model, settings) |> embed()
        unmarked(sentence)
      end

      # A space kept before #271 named a connection.
      assert said.("openai:" <> @small, %{"connection" => "OpenAI"}) ==
               "No model provider of this site is picked for it yet. Pick one, and its model, under \"Model for embeddings\"."

      assert said.(@small, %{"provider" => "gone"}) ==
               "This site has no model provider \"gone\" now. Pick another under \"Model for embeddings\"."

      assert said.("gpt-4o", %{"provider" => "openai"}) ==
               "OpenAI has no model \"gpt-4o\" that embeds."

      turn_off!(ctx.openai, ctx)
      assert said.(@small, %{"provider" => "openai"}) == "The model's provider is turned off."
      refute_received {:asked, _host, _key, _body}
    end

    test "another site's provider is no provider of this one", ctx do
      other = create_site!()

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      on_provider!(other, actor: stranger, kind: "google", keys: ["test-google"])

      assert {:error, sentence} =
               ctx.site |> space("gemini-embedding-001", %{"provider" => "google"}) |> embed()

      assert unmarked(sentence) =~ "This site has no model provider \"google\" now."
    end
  end

  test "the site's own row of the model gives its price, and turns it off", ctx do
    box =
      on_provider!(ctx.site,
        actor: ctx.admin,
        kind: "openai_compatible",
        name: "Gateway",
        base_url: "https://93.184.215.30/v1",
        keys: ["sk-test-gateway"]
      )

    opts = [actor: ctx.admin, tenant: ctx.site.id]
    space = space(ctx.site, "our-embedder", %{"provider" => box.slug})
    assert {:ok, %{price: nil}} = Embedder.model(ReqLlm, space, space.model)

    row =
      Model
      |> Ash.Changeset.for_create(
        :add,
        %{
          provider_id: box.id,
          model_id: "our-embedder",
          name: "Ours",
          added_by_hand?: true,
          price_in: "0.5"
        },
        opts
      )
      |> Ash.create!()

    assert {:ok, %{price: 0.5}} = Embedder.model(ReqLlm, space, space.model)

    row |> Ash.Changeset.for_update(:update, %{off: true}, opts) |> Ash.update!()
    assert {:error, "The model is turned off."} = Embedder.model(ReqLlm, space, space.model)
  end

  defp turn_off!(%ModelProvider{} = provider, ctx) do
    provider
    |> Ash.Changeset.for_update(:update, %{turned_off: true, reason: "A test."},
      actor: ctx.admin,
      tenant: ctx.site.id
    )
    |> Ash.update!()
  end
end

defmodule MishkaAutomation.Knowledge.Embedder.StubContractTest do
  @moduledoc "The test kit's embedder against the test kit's embedder contract."
  use MishkaAutomation.Test.KnowledgeEmbedderCase,
    module: MishkaAutomation.Test.KnowledgeStubEmbedder,
    settings: %{"concepts" => [["refund"], ["shipping"]]}
end
