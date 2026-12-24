# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.PinnedCallTest do
  @moduledoc """
  A call to a model provider connects to the address that was checked (#291,
  `MishkaAutomation.AI.Auth.options/2`): the model call as text, as an object and as a stream, the
  check of a typed key, and Knowledge's embeds, reranks and recordings, over real TCP and TLS to servers on
  this machine. Names are answered by a resolver of the test and end in `.example`, which no DNS
  knows, so a library that looked the name up again would reach nothing.
  """
  # The resolver, the private hosts and the ways out are the node's config.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge, only: [on_provider!: 2, recording: 1, voice_model!: 2]

  alias MishkaAutomation.AI.{Auth, Call, OnProvider}
  alias MishkaAutomation.AI.Hooks.KeyCheck
  alias MishkaAutomation.AI.Parser.Recording
  alias MishkaAutomation.Connection.Address
  alias MishkaAutomation.Knowledge.Embedder
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Test.Helpers.Http

  @json [{"content-type", "application/json"}]
  @schema %{
    "type" => "object",
    "properties" => %{"word" => %{"type" => "string"}},
    "required" => ["word"],
    "additionalProperties" => false
  }

  setup :automation_site

  setup do
    env!(:allow_private_hosts, true)
    env!(Address, private_hosts: ["localhost", "models.example"])
    resolve!(%{"models.example" => {127, 0, 0, 1}, "other.example" => {127, 0, 0, 1}})
  end

  # `names` by host; every lookup of one is told to the test.
  defp resolve!(names) do
    test = self()

    env!(:resolver, fn host, family ->
      send(test, {:resolved, to_string(host), family})

      case {family, names[to_string(host)]} do
        {:inet, {_a, _b, _c, _d} = address} -> {:ok, [address]}
        _none -> {:error, :nxdomain}
      end
    end)
  end

  defp env!(key, value) do
    before = Application.fetch_env(:mishka_automation, key)
    Application.put_env(:mishka_automation, key, value)

    on_exit(fn ->
      case before do
        {:ok, old} -> Application.put_env(:mishka_automation, key, old)
        :error -> Application.delete_env(:mishka_automation, key)
      end
    end)
  end

  defp named!(ctx, stand_in, opts \\ []) do
    AI.provider!(%{stand_in | url: "http://models.example:#{stand_in.port}"}, opts ++ opts(ctx))
    resolved()
    stand_in
  end

  defp ask(ctx),
    do: %{
      site_id: ctx.site.id,
      job: "default",
      messages: [%{role: "user", content: "One word for hello."}],
      max_tokens: 64
    }

  # The names looked up so far, once each family.
  defp resolved(names \\ []) do
    receive do
      {:resolved, name, :inet} -> resolved([name | names])
      {:resolved, _name, :inet6} -> resolved(names)
    after
      0 -> names
    end
  end

  defp told(chunk), do: send(self(), {:chunk, chunk})

  test "a model call goes to the checked address and names its host, looked up once", ctx do
    stand_in = named!(ctx, AI.stand_in!())
    host = "models.example:#{stand_in.port}"

    calls = [
      {{:text, "Hi"}, fn -> Call.text(ask(ctx)) end},
      {{:text, "Hi"}, fn -> Call.stream(ask(ctx), on_chunk: &told/1) end},
      {{:object, %{"word" => "Hi"}}, fn -> Call.object(Map.put(ask(ctx), :schema, @schema)) end}
    ]

    for {turn, call} <- calls do
      AI.expect_call(stand_in, turn)
      assert {:ok, _answer} = call.()
      assert %{headers: %{"host" => ^host}} = AI.assert_asked(stand_in)
      assert resolved() == ["models.example"]
    end

    assert_received {:chunk, "Hi"}
  end

  test "an address inside this network is still refused, a named private host still works", ctx do
    stand_in = AI.stand_in!([{:text, "Hi"}, {:text, "Hi"}])
    named!(ctx, stand_in)
    env!(:allow_private_hosts, false)

    assert {:error, sentence} = Call.text(ask(ctx))
    assert sentence =~ "inside this network"
    assert {:error, _sentence} = Call.stream(ask(ctx), on_chunk: &told/1)
    refute_received {:ai_stand_in, _port, _seen}

    # config/test.exs names localhost, as a host names its own model server.
    AI.provider!(stand_in, opts(ctx))
    assert {:ok, _answer} = Call.text(ask(ctx))
    assert {:ok, _answer} = Call.stream(ask(ctx), on_chunk: &told/1)
  end

  @tag :capture_log
  test "TLS asks for the provider's name and checks its certificate against it", ctx do
    %{port: port, cacerts: cacerts} = Http.listen_tls!(~c"models.example", 400)
    env!(Call, req_http_options: [connect_options: [transport_opts: [cacerts: cacerts]]])

    calls = [
      fn -> Call.text(ask(ctx)) end,
      fn -> Call.stream(ask(ctx), on_chunk: &told/1) end
    ]

    AI.provider!(%{url: "https://models.example:#{port}", port: port}, opts(ctx))

    for call <- calls do
      assert {:error, sentence} = call.()
      assert unmarked(sentence) =~ "The provider answered 400"
      assert_received {:served, ~c"models.example"}
    end

    other = %{url: "https://other.example:#{port}", port: port}
    AI.provider!(other, [limits: %{tries: 0}, fallback: false] ++ opts(ctx))

    for call <- calls do
      assert {:error, _sentence} = call.()
      refute_received {:served, _name}
    end
  end

  test "the check of a typed key goes there too" do
    test = self()
    env!(KeyCheck, [])

    port =
      Http.listen!(fn request ->
        send(test, {:asked, request.path, request.headers["host"]})
        {200, @json, ~s({"data":[]})}
      end)

    data = %{
      kind: "openai_compatible",
      wire: :openai_chat,
      base_url: "http://models.example:#{port}/v1",
      headers: %{},
      key: "sk-test-not-a-real-key",
      checked: nil
    }

    assert {:reply, %{checked: :ok}} = KeyCheck.call(data)
    host = "models.example:#{port}"
    assert_received {:asked, "/v1/models", ^host}
    assert resolved() == ["models.example"]
  end

  test "Knowledge's embeds, reranks and recordings go there too", ctx do
    test = self()
    env!(Embedder.ReqLlm, [])

    port =
      Http.listen!(fn request ->
        send(test, {:asked, request.path, request.headers["host"]})

        {200, @json,
         ~s({"data":[{"index":0,"embedding":[0.1,0.2]}],"usage":{"prompt_tokens":2,"total_tokens":2},"results":[{"index":0,"relevance_score":0.9}],"text":"Hello."})}
      end)

    host = "models.example:#{port}"

    provider =
      on_provider!(ctx.site,
        actor: ctx.admin,
        kind: "openai_compatible",
        base_url: "http://#{host}/v1",
        keys: ["sk-test-not-a-real-key"]
      )

    context = %{site_id: ctx.site.id, settings: %{"provider" => provider.slug}}
    _saved = resolved()

    assert {:ok, %{vectors: [[_one, _two]]}} =
             Embedder.ReqLlm.embed(["refunds"], %{model: "small", purpose: :document}, context)

    assert_received {:asked, "/v1/embeddings", ^host}
    assert resolved() == ["models.example"]

    # Only Cohere's own host offers rerank models, so the call is made as the reranker makes it.
    {:ok, found} = OnProvider.find(ctx.site.id, provider.slug, "small", :embeds)
    call = [kind: :rerank, job: "knowledge.rerank", texts: ["refunds", "a"], could_not: & &1]

    assert {:ok, %{results: [%{index: 0}]}, _used} =
             OnProvider.call(ctx.site.id, found, call, fn [query | documents], options ->
               ReqLLM.rerank(
                 "cohere:rerank-v3.5",
                 [query: query, documents: documents, max_retries: 0] ++ options
               )
             end)

    assert_received {:asked, _path, ^host}
    assert resolved() == ["models.example"]

    voice_model!(ctx.site, provider)
    on_exit(fn -> voice_model!(ctx.site, nil) end)

    assert {:ok, %{blocks: [%{text: "Hello."}]}} =
             Recording.parse(recording(1), %{site_id: ctx.site.id, media_type: "audio/wav"})

    assert_received {:asked, "/v1/audio/transcriptions", ^host}
    assert resolved() == ["models.example"]
  end

  @tag :capture_log
  test "a redirect is not followed, so no key goes to another place", ctx do
    test = self()

    port =
      Http.listen!(fn request ->
        send(test, {:asked, request.path})
        {307, [{"location", "http://other.example/taken"} | @json], "{}"}
      end)

    AI.provider!(
      %{url: "http://models.example:#{port}", port: port},
      [limits: %{tries: 0}, fallback: false] ++ opts(ctx)
    )

    assert {:error, sentence} = Call.text(ask(ctx))
    assert unmarked(sentence) =~ "307"
    assert_received {:asked, "/v1" <> _path}

    # A stream reads the redirect as an answer without a word.
    assert {:ok, %{text: ""}} = Call.stream(ask(ctx), on_chunk: &told/1)
    assert_received {:asked, "/v1" <> _path}

    refute_received {:asked, _again}
    refute "other.example" in resolved()
  end

  test "a name that answers another address a moment later is not asked again" do
    test = self()

    port =
      Http.listen!(fn _request ->
        send(test, :asked)
        {200, @json, "{}"}
      end)

    assert {:ok, base} = Auth.address("http://models.example:#{port}")
    resolve!(%{"models.example" => {10, 0, 0, 5}})

    [req_http_options: http] = base |> Auth.options([]) |> Keyword.delete(:base_url)
    assert {:ok, %{status: 200}} = Req.get([url: base[:base_url], retry: false] ++ http)
    assert_received :asked
  end
end
