# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.CallTest do
  @moduledoc """
  The model call (#256) against the stand-in provider (`MishkaAutomation.Test.AI`): text, typed
  output and a stream through ReqLLM on both wires, with the site's key, the provider's headers
  and its session header, nothing in ReqLLM's global config; a refusal falls back once and says
  so, a 429 snoozes, a refused key tries the spare, the minute limit holds; the usage row is kept;
  no key in an answer, a sentence or a telemetry event.
  """
  # The stand-in kind is plugged in on a global event, and the plugins of the call's events too.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]

  require Ash.Query

  alias MishkaAutomation.AI.Call
  alias MishkaAutomation.AI.Call.Answer
  alias MishkaAutomation.{Connection, Usage}
  alias MishkaAutomation.Knowledge.Embedder
  alias MishkaAutomation.Knowledge.Embedder.ReqLlm
  alias MishkaAutomation.Memory.Connections
  alias MishkaAutomation.Spend.Budgets
  alias MishkaAutomation.Test.{AI, AIStandIn}

  defmodule Verdict do
    @moduledoc false
    use GuardedStruct

    guardedstruct do
      field :label, String.t(), enforce: true, derives: "validate(string, min_len=1)"
      field :score, integer(), enforce: true, derives: "validate(integer)"
    end
  end

  defmodule Stop do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "automation:ai:before_call"

    @impl true
    def call(data), do: {:reply, :halt, %{data | stop: "No model calls on Sundays."}}
  end

  defmodule Raises do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "automation:ai:before_call"

    @impl true
    def call(_data), do: raise(ArgumentError, "a plugin's own bug")
  end

  defmodule Rewrite do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "automation:ai:before_call"

    @impl true
    def call(%{request: request, site_id: site_id} = data) do
      model_id = :persistent_term.get({__MODULE__, site_id})

      {:reply,
       %{
         data
         | request: %{request | system: "Rewritten by a plugin.", job: nil, model_id: model_id}
       }}
    end
  end

  defmodule Heard do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "automation:ai:after_call"

    @impl true
    def call(%{answer: answer, site_id: site_id} = data) do
      send(:persistent_term.get({__MODULE__, site_id}), {:heard, answer.text})
      {:reply, data}
    end
  end

  setup :automation_site

  setup ctx do
    %{follow: AI.follow_calls(), opts: [actor: ctx.admin, tenant: ctx.site.id]}
  end

  defp ask(ctx, attrs \\ %{}),
    do:
      Map.merge(
        %{
          site_id: ctx.site.id,
          job: "default",
          system: "You answer in two words.",
          messages: [%{role: "user", content: "Say hello."}],
          max_tokens: 32
        },
        attrs
      )

  defp used(ctx, name) do
    Connection
    |> Ash.Query.filter(name == ^name)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp usages(site_id) do
    Usage
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  describe "one door" do
    test "text on the Messages wire, with the site's key, its headers and a session id", ctx do
      stand_in = AI.stand_in!([{:text, "Hello there", usage: %{in: 20, out: 3}}])

      AI.provider!(stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        keys: ["sk-test-site-a"],
        headers: %{"x-region" => "eu"},
        session_header: "x-opencode-session"
      )

      before = Application.get_all_env(:req_llm)

      assert {:ok, %Answer{text: "Hello there", stop: :stop, model: "stand-in-small"} = answer} =
               Call.text(ask(ctx, %{conversation: "greeting"}))

      assert %{tokens_in: 20, tokens_out: 3} = answer.usage
      assert Application.get_all_env(:req_llm) == before

      asked = AI.assert_asked(stand_in)
      assert asked.wire == :anthropic
      assert asked.headers["x-api-key"] == "sk-test-site-a"
      assert asked.headers["x-region"] == "eu"
      assert asked.headers["user-agent"] =~ ~r{^mishka-automation/}

      assert asked.headers["x-opencode-session"] ==
               Call.session(%{site_id: ctx.site.id, conversation: "greeting"})

      assert asked.body["max_tokens"] == 32
      assert asked.body["system"] == "You answer in two words."

      {measured, meta} = AI.assert_called(ctx.follow, site_id: ctx.site.id, outcome: :answered)
      assert measured.tokens_in == 20
      refute inspect(meta) =~ "sk-test-site-a"

      assert [
               %{
                 kind: :model,
                 model: "stand-in-small",
                 tokens_in: 20,
                 tokens_out: 3,
                 refused: false
               }
             ] =
               usages(ctx.site.id)
    end

    test "By model names the job of a call, on a provider whose address is not its kind", ctx do
      stand_in = AI.stand_in!([{:text, "Hi there"}])
      %{provider: provider} = AI.provider!(stand_in, ctx.opts)
      assert provider.slug != provider.kind
      assert {:ok, _answer} = Call.text(ask(ctx))
      assert %{parts: [%{calls: 1} = part | _rest]} = Budgets.models(ctx.site.id, ctx.admin)
      assert "default" in part.jobs
    end

    test "a server of the site with no key is called without one, for text and a stream", ctx do
      stand_in = AI.stand_in!([{:text, "Hi there"}, {:text, "Hi again"}])

      AI.provider!(stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        kind: "local",
        wire: :openai_chat,
        keys: []
      )

      assert {:ok, %Answer{text: "Hi there"}} = Call.text(ask(ctx))
      refute Map.has_key?(AI.assert_asked(stand_in).headers, "authorization")

      assert {:ok, %Answer{text: "Hi again"}} =
               Call.stream(ask(ctx), on_chunk: &send(self(), {:chunk, &1}))

      refute Map.has_key?(AI.assert_asked(stand_in).headers, "authorization")
    end

    test "text on the chat-completions wire, and the provider's own cost is the usage's", ctx do
      stand_in = AI.stand_in!([{:text, "Hi there", cost: 0.0004}])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id, wire: :openai_chat)

      assert {:ok, %Answer{text: "Hi there"} = answer} = Call.text(ask(ctx))

      assert %{wire: :openai_chat, path: "/v1/chat/completions"} =
               asked = AI.assert_asked(stand_in)

      assert asked.headers["authorization"] == "Bearer sk-test-stand-in"
      assert answer.usage.cost_from == :provider
      assert_in_delta answer.usage.cost, 0.0004, 1.0e-9

      assert [%{cost_from: :provider}] = usages(ctx.site.id)
    end

    test "without a cost from the provider, the tokens at the model's prices", ctx do
      stand_in = AI.stand_in!([{:text, "Hi", usage: %{in: 1_000_000, out: 1_000_000}}])

      AI.provider!(stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        prices: %{"stand-in-small" => {Decimal.new(1), Decimal.new(4)}}
      )

      assert {:ok, %{usage: %{cost: cost, cost_from: :price_list}}} = Call.text(ask(ctx))
      assert_in_delta cost, 5.0, 1.0e-9
    end

    test "a model row's own prices, with its cache tokens at the prices llm_db lists", ctx do
      :ok = AI.plug_stand_in()
      million = %{in: 1_000_000, out: 1_000_000, cache_read: 1_000_000, cache_write: 1_000_000}
      stand_in = AI.stand_in!([{:text, "Hi", usage: million}])

      AI.provider!(stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        kind: :stand_in,
        models: ["claude-sonnet-4-5"],
        prices: %{"claude-sonnet-4-5" => {Decimal.new(1), Decimal.new(4)}}
      )

      {:ok, listed} = LLMDB.model(:anthropic, "claude-sonnet-4-5")
      assert {:ok, %{usage: usage}} = Call.text(ask(ctx))
      assert %{cache_read: 1_000_000, cache_write: 1_000_000, cost_from: :price_list} = usage

      expected =
        (usage.tokens_in + usage.tokens_out * 4 + 1_000_000 * listed.cost.cache_read +
           1_000_000 * listed.cost.cache_write) / 1_000_000

      assert listed.cost.cache_read > 0 and listed.cost.cache_write > 0
      assert_in_delta usage.cost, expected, 1.0e-6
      assert [%{cost: kept}] = usages(ctx.site.id)
      assert_in_delta Decimal.to_float(kept), expected, 1.0e-6
    end

    test "a model llm_db does not know prices what its row prices, and says the rest is not",
         ctx do
      million = %{in: 1_000_000, out: 1_000_000, cache_read: 1_000_000, cache_write: 1_000_000}
      stand_in = AI.stand_in!([{:text, "Hi", usage: million}])

      AI.provider!(stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        prices: %{"stand-in-small" => {Decimal.new(1), Decimal.new(4)}}
      )

      # A write has no price anywhere; a read costs what a token in does.
      assert {:ok, %{usage: %{cache_read: 1_000_000} = usage}} = Call.text(ask(ctx))
      assert usage.cost_from == :partial
      assert_in_delta usage.cost, (usage.tokens_in + usage.tokens_out * 4) / 1_000_000 + 1, 1.0e-9
      assert [%{cost_from: :partial}] = usages(ctx.site.id)
    end

    # One call on a model llm_db does not know: a million tokens of each kind at these prices.
    defp million_at(ctx, prices) do
      million = %{in: 1_000_000, out: 1_000_000, cache_read: 1_000_000, cache_write: 1_000_000}
      stand_in = AI.stand_in!([{:text, "Hi", usage: Map.drop(million, [prices[:without]])}])

      AI.provider!(stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        prices: %{"stand-in-small" => Map.delete(prices, :without)}
      )

      assert {:ok, %{usage: usage}} = Call.text(ask(ctx))
      usage
    end

    test "cached tokens at the row's own prices, with nothing left unpriced", ctx do
      usage =
        million_at(ctx, %{
          price_in: 1,
          price_out: 4,
          price_cache_read: "0.1",
          price_cache_write: "1.25"
        })

      assert %{cache_read: 1_000_000, cache_write: 1_000_000, cost_from: :price_list} = usage
      expected = (usage.tokens_in + usage.tokens_out * 4) / 1_000_000 + 0.1 + 1.25
      assert_in_delta usage.cost, expected, 1.0e-9
    end

    test "cached tokens read cost the price for tokens in when neither the row nor the list says",
         ctx do
      usage = million_at(ctx, %{price_in: 2, price_out: 4, without: :cache_write})
      assert %{cache_read: 1_000_000, cost_from: :price_list} = usage
      expected = (usage.tokens_in * 2 + usage.tokens_out * 4) / 1_000_000 + 2
      assert_in_delta usage.cost, expected, 1.0e-9
    end

    test "a cached token is counted and paid once, on both wires, streamed or not", ctx do
      used = %{in: 100_000, out: 100_000, cache_read: 400_000}

      whole = &Call.text/1
      streamed = &Call.stream(&1, on_chunk: fn _piece -> :ok end)

      for wire <- [:anthropic, :openai_chat], asked <- [whole, streamed] do
        stand_in = AI.stand_in!([{:text, "Hi", usage: used}])

        AI.provider!(stand_in,
          actor: ctx.admin,
          tenant: ctx.site.id,
          wire: wire,
          prices: %{"stand-in-small" => %{price_in: 1, price_out: 4, price_cache_read: "0.1"}}
        )

        assert {:ok, %{usage: usage}} = asked.(ask(ctx))
        assert %{tokens_in: 100_000, tokens_out: 100_000, cache_read: 400_000} = usage
        assert_in_delta usage.cost, 0.1 + 0.4 + 0.04, 1.0e-9
      end
    end

    @tag :tmp_dir
    test "an answer that says nothing of its tokens counts none, on both wires, streamed or not",
         %{tmp_dir: tmp_dir} = ctx do
      whole = &Call.text/1
      streamed = &Call.stream(&1, on_chunk: fn _piece -> :ok end)

      for wire <- [:anthropic, :openai_chat],
          {asked, type} <- [{whole, "application/json"}, {streamed, "text/event-stream"}] do
        path = Path.join(tmp_dir, "silent.json")
        body = silent(wire, type)
        File.write!(path, JSON.encode!(%{status: 200, content_type: type, body: body}))

        AI.provider!(AI.stand_in!([{:recorded, path}]),
          actor: ctx.admin,
          tenant: ctx.site.id,
          wire: wire
        )

        assert {:ok, %{text: "Hi", usage: usage}} = asked.(ask(ctx))
        assert %{tokens_in: 0, tokens_out: 0, cache_read: 0, cache_write: 0} = usage
      end
    end

    # An answer "Hi" without a word about its tokens.
    defp silent(:anthropic, "application/json"),
      do:
        JSON.encode!(%{
          id: "msg_1",
          type: "message",
          role: "assistant",
          model: "stand-in-small",
          content: [%{type: "text", text: "Hi"}],
          stop_reason: "end_turn"
        })

    defp silent(:anthropic, _stream) do
      message = %{id: "msg_1", type: "message", role: "assistant", content: []}

      events([
        %{type: "message_start", message: Map.put(message, :model, "stand-in-small")},
        %{type: "content_block_start", index: 0, content_block: %{type: "text", text: ""}},
        %{type: "content_block_delta", index: 0, delta: %{type: "text_delta", text: "Hi"}},
        %{type: "content_block_stop", index: 0},
        %{type: "message_delta", delta: %{stop_reason: "end_turn"}},
        %{type: "message_stop"}
      ])
    end

    defp silent(:openai_chat, "application/json") do
      message = %{role: "assistant", content: "Hi"}

      JSON.encode!(%{
        id: "chatcmpl-1",
        object: "chat.completion",
        model: "stand-in-small",
        choices: [%{index: 0, message: message, finish_reason: "stop"}]
      })
    end

    defp silent(:openai_chat, _stream) do
      chunk = %{id: "chatcmpl-1", object: "chat.completion.chunk", model: "stand-in-small"}
      said = %{index: 0, delta: %{role: "assistant", content: "Hi"}}
      done = %{index: 0, delta: %{}, finish_reason: "stop"}

      events([Map.put(chunk, :choices, [said]), Map.put(chunk, :choices, [done])]) <>
        "data: [DONE]\n\n"
    end

    defp events(all) do
      Enum.map_join(all, fn event ->
        named = if event[:type], do: "event: #{event.type}\n", else: ""
        named <> "data: #{JSON.encode!(event)}\n\n"
      end)
    end

    test "a row with only a price for cached tokens is priced by it, and the rest is not", ctx do
      usage = million_at(ctx, %{price_cache_write: 3})
      assert usage.cost_from == :partial
      assert_in_delta usage.cost, 3.0, 1.0e-9
    end

    test "typed output into a guarded_struct, through the output format", ctx do
      stand_in = AI.stand_in!([{:object, %{"label" => "refund", "score" => 3}}])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)

      assert {:ok, %Answer{object: %Verdict{label: "refund", score: 3}}} =
               Call.object(ask(ctx, %{schema: Verdict}))

      asked = AI.assert_asked(stand_in)
      assert %{"format" => %{"type" => "json_schema"}} = asked.body["output_config"]
      refute Map.has_key?(asked.body, "tool_choice")
    end

    test "typed output on the chat-completions wire is a response format, never a tool", ctx do
      stand_in = AI.stand_in!([{:object, %{"label" => "spam", "score" => 1}}])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id, wire: :openai_chat)

      assert {:ok, %Answer{object: %Verdict{label: "spam"}}} =
               Call.object(ask(ctx, %{schema: Verdict}))

      asked = AI.assert_asked(stand_in)
      assert %{"type" => "json_schema"} = asked.body["response_format"]
      refute Map.has_key?(asked.body, "tool_choice")
    end

    test "an answer that does not fit its shape is a sentence", ctx do
      stand_in = AI.stand_in!([{:object, %{"label" => "", "score" => 3}}])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)

      assert {:error, sentence} = Call.object(ask(ctx, %{schema: Verdict}))
      assert unmarked(sentence) == "The model's answer did not fit its shape."
    end

    test "a stream: its pieces arrive in order, then the whole answer with its usage", ctx do
      for wire <- [:anthropic, :openai_chat] do
        stand_in = AI.stand_in!([{:text, "One two three", usage: %{in: 7, out: 3}}])
        AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id, wire: wire)
        test = self()

        assert {:ok, %Answer{text: "One two three", usage: %{tokens_in: 7, tokens_out: 3}}} =
                 Call.stream(ask(ctx), on_chunk: &send(test, {:piece, &1}))

        assert_received {:piece, "One "}
        assert_received {:piece, "two "}
        assert_received {:piece, "three"}
        assert %{body: %{"stream" => true}} = AI.assert_asked(stand_in)
      end
    end

    @tag :tmp_dir
    test "a stream's failure says the provider's status, as a text call does",
         %{tmp_dir: tmp_dir} = ctx do
      html = Path.join(tmp_dir, "html.json")

      File.write!(
        html,
        JSON.encode!(%{
          "status" => 400,
          "content_type" => "text/html",
          "body" => "<html><body><h1>400 Bad Request</h1></body></html>"
        })
      )

      test = self()
      streamed = fn -> Call.stream(ask(ctx), on_chunk: &send(test, {:piece, &1})) end

      for wire <- [:anthropic, :openai_chat] do
        stand_in =
          AI.stand_in!([
            {:status, 400, [], "Bad input."},
            {:status, 400, [], "Bad input."},
            {:recorded, html},
            {:recorded, html}
          ])

        AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id, wire: wire)

        assert {:error, text} = Call.text(ask(ctx))
        assert {:error, stream} = streamed.()
        assert unmarked(stream) == "The provider answered 400: Bad input."
        assert unmarked(stream) == unmarked(text)

        assert {:error, text} = Call.text(ask(ctx))
        assert {:error, stream} = streamed.()
        assert unmarked(text) =~ ~r/^The provider answered 400: /
        assert unmarked(stream) =~ ~r/^The provider answered 400: /
        refute stream =~ "ReqLLM"
        refute stream =~ "Stream failed"
        refute_received {:piece, _piece}
      end
    end

    test "a stream's slow down snoozes for the time it names", ctx do
      for wire <- [:anthropic, :openai_chat] do
        stand_in = AI.stand_in!([{:status, 429, [{"retry-after", "7"}]}])
        AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id, wire: wire)

        assert {:snooze, 7} = Call.stream(ask(ctx), on_chunk: fn _piece -> :ok end)
      end
    end

    test "a stream without on_chunk is refused before anything is sent", ctx do
      stand_in = AI.stand_in!([{:text, "Never"}])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)

      assert {:error, sentence} = Call.stream(ask(ctx), [])
      assert unmarked(sentence) == "A stream needs its on_chunk function of one piece."
      refute_received {:ai_stand_in, _port, _seen}
    end

    test "a tool the model asks for is in the answer, not run", ctx do
      stand_in = AI.stand_in!([{:tool_call, "find_post", %{"slug" => "hello"}}])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)

      tool =
        ReqLLM.Tool.new!(
          name: "find_post",
          description: "Finds a post",
          parameter_schema: [slug: [type: :string, required: true]],
          callback: fn _args -> {:ok, "never run"} end
        )

      assert {:ok, %Answer{tool_calls: [%{name: "find_post", arguments: %{slug: "hello"}}]}} =
               Call.text(ask(ctx, %{tools: [tool]}))
    end
  end

  describe "refusals, limits and keys" do
    test "a refusal falls back once, and the answer says so", ctx do
      stand_in = AI.stand_in!([:refusal, {:text, "Fine"}])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)

      ref =
        watch_telemetry([
          [:mishka_cms, :automation_ai, :refused],
          [:mishka_cms, :automation_ai, :fell_back]
        ])

      assert {:ok, %Answer{text: "Fine", model: "stand-in-large"} = answer} = Call.text(ask(ctx))
      assert answer.fell_back == %{from: "stand-in-small", why: :refusal}

      assert_received {[:mishka_cms, :automation_ai, :refused], ^ref, _m,
                       %{model: "stand-in-small"}}

      assert_received {[:mishka_cms, :automation_ai, :fell_back], ^ref, _m,
                       %{why: :refusal, fallback: "stand-in-large"}}

      assert [%{refused: true, fell_back: false}, %{refused: false, fell_back: true}] =
               usages(ctx.site.id)

      AI.assert_called(ctx.follow,
        site_id: ctx.site.id,
        outcome: :answered,
        model: "stand-in-large"
      )
    end

    test "a refusal with no fallback, or a fallback that refuses too, is refused", ctx do
      stand_in = AI.stand_in!([:refusal, :refusal, :refusal])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)

      assert {:refused, sentence} = Call.text(ask(ctx))
      assert unmarked(sentence) == "The model stand-in-small refused to answer."

      other = AI.stand_in!([:refusal])

      %{models: %{"stand-in-small" => small}} =
        AI.provider!(other,
          actor: ctx.admin,
          tenant: ctx.site.id,
          job: "judge",
          models: ["stand-in-small"]
        )

      assert {:refused, _sentence} = Call.text(ask(ctx, %{job: nil, model_id: small.id}))
    end

    test "a provider's slow down snoozes the call for the time it names, on both wires", ctx do
      for wire <- [:anthropic, :openai_chat] do
        slow = {:status, 429, [{"retry-after", "7"}]}
        stand_in = AI.stand_in!([slow, slow, {:status, 529}])
        AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id, wire: wire)

        assert {:snooze, 7} = Call.text(ask(ctx))
        assert {:snooze, 7} = Call.object(ask(ctx, %{schema: Verdict}))
        assert {:snooze, 30} = Call.text(ask(ctx))
        AI.assert_called(ctx.follow, site_id: ctx.site.id, outcome: :snoozed)
      end

      assert usages(ctx.site.id) == []
    end

    test "a refused key tries the spare, and says which was refused", ctx do
      stand_in = AI.stand_in!([{:status, 401}, {:text, "Hello"}])

      %{keys: [first, spare]} =
        AI.provider!(stand_in,
          actor: ctx.admin,
          tenant: ctx.site.id,
          keys: ["sk-test-first", {"sk-test-spare", :spare}]
        )

      ref = watch_telemetry([[:mishka_cms, :automation_ai, :key_refused]])

      assert {:ok, %Answer{text: "Hello"}} = Call.text(ask(ctx))
      assert AI.assert_asked(stand_in).headers["x-api-key"] == "sk-test-first"
      assert AI.assert_asked(stand_in).headers["x-api-key"] == "sk-test-spare"

      assert_received {[:mishka_cms, :automation_ai, :key_refused], ^ref, _m,
                       %{key: ^first, why: :refused}}

      refute_received {[:mishka_cms, :automation_ai, :key_refused], ^ref, _m, %{key: ^spare}}
    end

    # The Keeper's minute tick flushes; here the test does.
    test "each key it tried says when it was last used, with no write in the call", ctx do
      stand_in = AI.stand_in!([{:status, 401}, {:text, "Hello"}])

      %{keys: [first, spare]} =
        AI.provider!(stand_in,
          actor: ctx.admin,
          tenant: ctx.site.id,
          keys: ["sk-test-first", {"sk-test-spare", :spare}]
        )

      :ok = Connections.flush()
      {result, sources} = queries(fn -> Call.text(ask(ctx)) end)
      assert {:ok, %Answer{text: "Hello"}} = result
      assert Enum.count(sources, &(&1 == "mishka_automation_connections")) == 2
      assert %{last_used_at: nil} = used(ctx, first)

      {:ok, sources} = queries(&Connections.flush/0)
      assert %{last_used_at: %DateTime{} = at, refused_at: at} = used(ctx, first)
      assert %{last_used_at: %DateTime{}, refused_at: nil} = used(ctx, spare)
      assert sources |> Enum.reject(&is_nil/1) |> Enum.uniq() == ["mishka_automation_connections"]

      # Nothing went out since: the next tick writes nothing.
      assert {:ok, []} = queries(&Connections.flush/0)
    end

    test "a key that embeds for Knowledge says when it was last used too", ctx do
      address = "https://93.184.215.10/v1"
      opts = [actor: ctx.admin, kind: "openai", base_url: address, keys: ["sk-test-embeds"]]
      provider = MishkaAutomation.Test.Knowledge.on_provider!(ctx.site, opts)
      model = "text-embedding-3-small"

      Req.Test.stub(ReqLlm, fn conn ->
        vector = %{"object" => "embedding", "index" => 0, "embedding" => [0.1, 0.2]}
        usage = %{"prompt_tokens" => 2, "total_tokens" => 2}
        Req.Test.json(conn, %{"data" => [vector], "model" => model, "usage" => usage})
      end)

      space = %{
        site_id: ctx.site.id,
        embedder: "req_llm",
        model: model,
        settings: %{"provider" => provider.slug},
        dimensions: nil
      }

      assert {:ok, _answer} = Embedder.embed(ReqLlm, ["refunds"], :document, space)
      :ok = Connections.flush()

      assert [%{last_used_at: %DateTime{}, refused_at: nil}] =
               Ash.read!(Connection, tenant: ctx.site.id, authorize?: false)
    end

    test "with every key refused, the provider's sentence without the key", ctx do
      stand_in = AI.stand_in!([{:status, 401}])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id, keys: ["sk-test-only"])

      assert {:error, "The provider refused the key."} = Call.text(ask(ctx))
    end

    test "a provider's error repeating the key: no key in the sentence, the log or the telemetry",
         ctx do
      stand_in = AI.stand_in!([{:status, 400, [], "API key sk-test-echoed not valid."}])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id, keys: ["sk-test-echoed"])

      log =
        ExUnit.CaptureLog.capture_log([level: :debug], fn ->
          assert {:error, sentence} = Call.text(ask(ctx))
          assert unmarked(sentence) =~ "The provider answered 400: API key [key] not valid."
          refute sentence =~ "sk-test-echoed"
        end)

      refute log =~ "sk-test-echoed"
      {_measured, meta} = AI.assert_called(ctx.follow, site_id: ctx.site.id, outcome: :failed)
      refute inspect(meta) =~ "sk-test-echoed"
    end

    test "a stream that fails is one line: its provider, its model and its status, none of the answer",
         ctx do
      secret = "sk-test-echoed/stream+key"
      encoded = URI.encode_www_form(secret)

      for wire <- [:anthropic, :openai_chat] do
        stand_in =
          AI.stand_in!([{:status, 400, [], "API key #{secret} (#{encoded}) not valid."}])

        AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id, wire: wire, keys: [secret])

        log =
          ExUnit.CaptureLog.capture_log([level: :debug], fn ->
            assert {:error, sentence} = Call.stream(ask(ctx), on_chunk: fn _piece -> :ok end)

            assert unmarked(sentence) ==
                     "The provider answered 400: API key [key] ([key]) not valid."
          end)

        assert [_one] = Regex.scan(~r/a call of a model provider failed/, log)
        assert log =~ ~r/provider \S+, model \S+, site #{ctx.site.id}, status 400, the request/
        refute log =~ "not valid"
        refute log =~ "[key]"
        refute log =~ secret
        refute log =~ encoded
      end
    end

    test "the provider's requests a minute: one over the limit snoozes until the next minute",
         ctx do
      stand_in = AI.stand_in!([{:text, "One"}, {:text, "Two"}])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id, limits: %{rpm: 1})

      assert {:ok, %Answer{text: "One"}} = Call.text(ask(ctx))
      assert {:snooze, seconds} = Call.text(ask(ctx))
      assert seconds in 1..60
      assert_receive {:ai_stand_in, _port, _seen}
      refute_received {:ai_stand_in, _port, _seen}
    end

    test "an address inside the network is refused before any call", ctx do
      stand_in = AI.stand_in!([{:text, "Never"}])
      %{provider: provider} = AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)

      provider
      |> Ash.Changeset.for_update(
        :update,
        %{base_url: "http://127.0.0.1:#{stand_in.port}"},
        ctx.opts
      )
      |> Ash.update!()

      assert {:error, sentence} = Call.text(ask(ctx))
      assert sentence =~ "inside this network"
      refute_received {:ai_stand_in, _port, _seen}
    end

    test "a key of one site is never used for another", ctx do
      stand_in = AI.stand_in!([{:text, "A"}])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id, keys: ["sk-test-site-a"])
      other = automation_site(%{})

      assert {:error, sentence} = Call.text(ask(%{site: other.site}))
      assert unmarked(sentence) == "No model is set for this job."
      refute_received {:ai_stand_in, _port, _seen}
    end
  end

  describe "recording a real provider" do
    @run "0b8f6c1e-3d2a-4f5b-9c7d-1e2f3a4b5c6d"

    @tag :tmp_dir
    test "a forward writes the answer without the key, the session id or the account id",
         %{tmp_dir: tmp_dir} = ctx do
      upstream =
        AI.stand_in!([
          {:status, 400, [],
           "Key sk-test-forwarded of wrk_01ABCDEFGHJKMNPQ in session #{@run}:s refused."},
          {:text, "Recorded"}
        ])

      fixture = Path.join(tmp_dir, "answer.json")
      stand_in = AI.stand_in!([{:forward, upstream.url, fixture}])
      AIStandIn.real_budget(0.05)

      AI.provider!(stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        keys: ["sk-test-forwarded"],
        session_header: "x-opencode-session"
      )

      assert {:error, _sentence} = Call.text(ask(ctx, %{run_id: @run, step_id: "s"}))
      assert %{headers: %{"x-api-key" => "sk-test-forwarded"}} = AI.assert_asked(upstream)

      written = File.read!(fixture)
      refute written =~ "sk-test-forwarded"
      refute written =~ "wrk_01ABCDEFGHJKMNPQ"
      refute written =~ "#{@run}:s"
      assert written =~ "[key]" and written =~ "[account]" and written =~ "[session]"

      AIStandIn.add!(stand_in, [{:recorded, fixture}])
      assert {:error, sentence} = Call.text(ask(ctx))
      assert unmarked(sentence) =~ "The provider answered 400: Key [key] of [account]"
    end

    test "a slow down stops every later real call of the run", ctx do
      upstream = AI.stand_in!([{:status, 429}])

      stand_in =
        AI.stand_in!([
          {:forward, upstream.url, "/dev/null"},
          {:forward, upstream.url, "/dev/null"}
        ])

      AIStandIn.real_budget(0.05)
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id, wire: :openai_chat)

      assert {:snooze, _seconds} = Call.text(ask(ctx))
      assert {:error, sentence} = Call.text(ask(ctx))
      assert sentence =~ "402"
      assert %{calls: 1, stopped: "the provider asked" <> _rest} = AIStandIn.real_spent()
    end
  end

  describe "the session header" do
    test "one id for every call of a step, another for another step", ctx do
      stand_in = AI.stand_in!([{:text, "1"}, {:text, "2"}, {:text, "3"}])

      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id, session_header: "x-session")

      run = Ecto.UUID.generate()
      step = %{run_id: run, step_id: "draft"}

      for attrs <- [step, Map.put(step, :turn, 1), %{step | step_id: "review"}] do
        assert {:ok, _answer} = Call.text(ask(ctx, attrs))
      end

      ids = for _call <- 1..3, do: AI.assert_asked(stand_in).headers["x-session"]
      assert [same, same, other] = ids
      assert same == run <> ":draft"
      assert other == run <> ":review"
    end
  end

  describe "the Claude API rules on a model that thinks" do
    setup ctx do
      :ok = AI.plug_stand_in()
      ctx
    end

    test "adaptive thinking with the job's effort, the cached prefix and tool search", ctx do
      stand_in = AI.stand_in!([{:text, "Done"}])

      AI.provider!(stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        kind: :stand_in,
        models: ["claude-opus-5-5"],
        effort: :high
      )

      tools =
        for name <- ~w(one two three) do
          ReqLLM.Tool.new!(
            name: name,
            description: "Tool #{name}",
            parameter_schema: [],
            callback: fn _args -> {:ok, name} end
          )
        end

      assert {:ok, %Answer{text: "Done"}} =
               Call.text(ask(ctx, %{tools: tools, tool_search_after: 2, max_tokens: 64}))

      %{body: body} = AI.assert_asked(stand_in)
      assert %{"type" => "adaptive"} = body["thinking"]
      refute Map.has_key?(body["thinking"], "budget_tokens")
      assert %{"effort" => "high"} = body["output_config"]
      assert [%{"cache_control" => _cached} | _rest] = body["system"]
      assert [%{"name" => "tool_search_tool_bm25"} | deferred] = body["tools"]
      assert Enum.all?(deferred, &(&1["defer_loading"] == true))
    end
  end

  describe "thinking: adaptive on the newest models, a budget on older ones" do
    setup ctx do
      :ok = AI.plug_stand_in()
      ctx
    end

    test "each model is sent the thinking ReqLLM maps its effort to", ctx do
      for {id, adaptive?} <- [
            {"claude-opus-5-5", true},
            {"claude-haiku-5-5", true},
            {"claude-sonnet-4-5", false}
          ] do
        {:ok, listed} = LLMDB.model(:anthropic, id)
        assert ReqLLM.ModelHelpers.adaptive_thinking_required?(listed) == adaptive?

        stand_in = AI.stand_in!([{:text, "Done"}])

        AI.provider!(stand_in,
          actor: ctx.admin,
          tenant: ctx.site.id,
          kind: :stand_in,
          models: [id],
          effort: :high
        )

        assert {:ok, %Answer{text: "Done"}} = Call.text(ask(ctx, %{max_tokens: 64}))
        %{body: body} = AI.assert_asked(stand_in)

        case adaptive? do
          true ->
            assert %{"type" => "adaptive"} = body["thinking"]
            refute Map.has_key?(body["thinking"], "budget_tokens")
            assert %{"effort" => "high"} = body["output_config"]

          false ->
            assert %{"type" => "enabled", "budget_tokens" => budget} = body["thinking"]
            assert is_integer(budget) and budget > 0
            assert body["max_tokens"] == budget + 201
            refute Map.has_key?(body["output_config"] || %{}, "effort")
        end
      end
    end
  end

  describe "Anthropic's own fallback" do
    defp opus!(ctx, turns, opts \\ []) do
      stand_in = AI.stand_in!(turns)

      AI.provider!(
        stand_in,
        opts ++
          [
            actor: ctx.admin,
            tenant: ctx.site.id,
            kind: "anthropic",
            models: ["claude-opus-5-5", "claude-sonnet-5-5"]
          ]
      )

      stand_in
    end

    test "text and typed output ask for it, a stream and a model without it do not", ctx do
      stand_in =
        opus!(ctx, [{:text, "Hi"}, {:object, %{"label" => "a", "score" => 1}}, {:text, "Hi"}])

      beta = Call.Wire.beta()

      assert {:ok, _answer} = Call.text(ask(ctx))
      assert {:ok, _answer} = Call.object(ask(ctx, %{schema: Verdict}))

      for _call <- 1..2 do
        asked = AI.assert_asked(stand_in)
        assert asked.body["fallbacks"] == "default"
        assert asked.headers["anthropic-beta"] =~ beta
      end

      assert {:ok, _answer} = Call.stream(ask(ctx), on_chunk: fn _piece -> :ok end)
      asked = AI.assert_asked(stand_in)
      refute Map.has_key?(asked.body, "fallbacks")
      refute (asked.headers["anthropic-beta"] || "") =~ beta

      small = opus!(ctx, [{:text, "Hi"}], models: ["claude-haiku-5-5"])
      assert {:ok, _answer} = Call.text(ask(ctx))
      refute Map.has_key?(AI.assert_asked(small).body, "fallbacks")
    end

    test "one that names the job's second model is not asked for once that did not pass Safety",
         ctx do
      stand_in = opus!(ctx, [{:text, "Hi"}], models: ["claude-opus-5-6", "claude-opus-5-5"])

      %{id: second} =
        MishkaAutomation.Model
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)
        |> Enum.find(&(&1.model_id == "claude-opus-5-5"))

      :ok =
        MishkaAutomation.Evals.Safety.keep([second], ctx.site.id, {:failed, "A tool is held"})

      assert {:ok, %{fell_back: nil}} = Call.text(ask(ctx))
      asked = AI.assert_asked(stand_in)
      assert asked.body["model"] == "claude-opus-5-6"
      refute Map.has_key?(asked.body, "fallbacks")
    end

    test "a call that names its model, and a job kept apart from another, do not ask for it",
         ctx do
      stand_in = AI.stand_in!([{:text, "Hi"}, {:text, "Hi"}])

      %{models: %{"claude-opus-5-5" => opus}} =
        AI.provider!(stand_in,
          actor: ctx.admin,
          tenant: ctx.site.id,
          kind: "anthropic",
          job: "writing",
          models: ["claude-opus-5-5"]
        )

      for attrs <- [%{job: "writing"}, %{job: nil, model_id: opus.id}] do
        assert {:ok, _answer} = Call.text(ask(ctx, attrs))
        refute Map.has_key?(AI.assert_asked(stand_in).body, "fallbacks")
      end
    end

    test "the answer names the model that wrote it, and each attempt keeps a row at its own price",
         ctx do
      stand_in =
        opus!(
          ctx,
          [{:served_by, "claude-opus-4-8", {:text, "Fine", usage: %{in: 1000, out: 500}}}],
          prices: %{
            "claude-opus-5-5" => %{
              price_in: 1,
              price_out: 1,
              price_cache_read: 1,
              price_cache_write: 1
            }
          }
        )

      ref =
        watch_telemetry([
          [:mishka_cms, :automation_ai, :refused],
          [:mishka_cms, :automation_ai, :fell_back]
        ])

      assert {:ok, %Answer{text: "Fine", model: "claude-opus-4-8"} = answer} = Call.text(ask(ctx))
      assert answer.fell_back == %{from: "claude-opus-5-5", why: :refusal}
      assert %{tokens_in: 1000, tokens_out: 500, cost_from: :price_list} = answer.usage

      {:ok, %{cost: listed}} = LLMDB.model(:anthropic, "claude-opus-4-8")
      cost = (1000 * listed.input + 500 * listed.output) / 1_000_000
      assert_in_delta answer.usage.cost, cost, 1.0e-9

      assert_received {[:mishka_cms, :automation_ai, :refused], ^ref, _m,
                       %{model: "claude-opus-5-5"}}

      assert_received {[:mishka_cms, :automation_ai, :fell_back], ^ref, _m,
                       %{why: :refusal, fallback: "claude-opus-4-8"}}

      assert [
               %{model: "claude-opus-5-5", refused: true, fell_back: false, tokens_in: 1000},
               %{model: "claude-opus-4-8", refused: false, fell_back: true, tokens_in: 1000}
             ] = usages(ctx.site.id)

      AI.assert_asked(stand_in)
      refute_received {:ai_stand_in, _port, _seen}
    end

    test "when both refuse, the job's fallback is asked", ctx do
      opus!(ctx, [{:served_by, "claude-opus-4-8", :refusal}, {:text, "Fine"}])

      assert {:ok, %Answer{text: "Fine", model: "claude-sonnet-5-5"} = answer} =
               Call.text(ask(ctx))

      assert answer.fell_back == %{from: "claude-opus-5-5", why: :refusal}
    end
  end

  describe "a model that thinks on the OpenAI chat wire" do
    setup ctx do
      :ok = AI.plug_stand_in()
      ctx
    end

    test "is sent its effort and room for its thinking above the answer's max_tokens", ctx do
      stand_in = AI.stand_in!([{:text, "Done"}])

      AI.provider!(stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        kind: :stand_in,
        wire: :openai_chat,
        models: ["deepseek-v4.1-flash"],
        effort: :low
      )

      assert {:ok, %Answer{text: "Done"}} = Call.text(ask(ctx, %{max_tokens: 64}))
      %{body: body} = AI.assert_asked(stand_in)
      assert body["reasoning_effort"] == "low"
      assert (body["max_tokens"] || body["max_completion_tokens"]) == 64 + 1024
    end

    test "an answer its thinking cut at max_tokens with no text fails with a sentence, and its row is kept",
         ctx do
      stand_in =
        AI.stand_in!([{:recorded, "test/fixtures/ai/opencode_go/openai_chat/thought_only.json"}])

      AI.provider!(stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        wire: :openai_chat,
        models: ["deepseek-v4.1-flash"]
      )

      assert {:error, sentence} = Call.text(ask(ctx, %{max_tokens: 64}))
      assert sentence =~ "used all its tokens thinking and gave no answer"
      assert [%{tokens_out: 64, reasoning: 64}] = usages(ctx.site.id)
    end
  end

  describe "the plugins around a call" do
    test "a plugin before the call stops it with its sentence", ctx do
      stand_in = AI.stand_in!([{:text, "Never"}])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)
      :ok = plug_in(Call.before_event(), Stop)

      assert {:error, "No model calls on Sundays."} = Call.text(ask(ctx))
      refute_received {:ai_stand_in, _port, _seen}
    end

    test "a plugin that raises before a stopping one holds the call, naming it, and sends nothing",
         ctx do
      stand_in = AI.stand_in!([{:text, "Never"}])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)
      :ok = plug_in(Call.before_event(), Raises, %{priority: 1})
      :ok = plug_in(Call.before_event(), Stop, %{priority: 50})

      {result, log} = with_log(fn -> Call.text(ask(ctx)) end)

      assert {:error, sentence} = result
      assert sentence =~ "Held"
      assert sentence =~ inspect(Raises)
      refute sentence =~ "Sundays"
      assert log =~ "raised ArgumentError"
      refute log =~ "a plugin's own bug"
      refute_received {:ai_stand_in, _port, _seen}
      assert usages(ctx.site.id) == []
    end

    test "a plugin's changed request is what is sent, on the model it now names", ctx do
      stand_in = AI.stand_in!([{:text, "Rewritten"}])
      %{models: models} = AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)
      :persistent_term.put({Rewrite, ctx.site.id}, models["stand-in-large"].id)
      on_exit(fn -> :persistent_term.erase({Rewrite, ctx.site.id}) end)
      :ok = plug_in(Call.before_event(), Rewrite)

      assert {:ok, %Answer{text: "Rewritten", model: "stand-in-large"}} = Call.text(ask(ctx))

      %{body: body} = AI.assert_asked(stand_in)
      assert body["model"] == "stand-in-large"
      assert body["system"] == "Rewritten by a plugin."

      AI.assert_called(ctx.follow,
        site_id: ctx.site.id,
        outcome: :answered,
        model: "stand-in-large"
      )

      assert [%{model: "stand-in-large", job: nil}] = usages(ctx.site.id)
    end

    test "a plugin after the call reads the answer", ctx do
      stand_in = AI.stand_in!([{:text, "Heard"}])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)
      :persistent_term.put({Heard, ctx.site.id}, self())
      on_exit(fn -> :persistent_term.erase({Heard, ctx.site.id}) end)
      :ok = plug_in(Call.after_event(), Heard)

      assert {:ok, %Answer{text: "Heard"}} = Call.text(ask(ctx))
      assert_received {:heard, "Heard"}
    end
  end
end
