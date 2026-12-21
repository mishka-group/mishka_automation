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

  alias MishkaAutomation.AI.Call
  alias MishkaAutomation.AI.Call.Answer
  alias MishkaAutomation.Test.{AI, AIStandIn}
  alias MishkaAutomation.Usage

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

    test "a provider's slow down snoozes the call for the time it names", ctx do
      stand_in = AI.stand_in!([{:status, 429, [{"retry-after", "7"}]}, {:status, 529}])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id, wire: :openai_chat)

      assert {:snooze, 7} = Call.text(ask(ctx))
      assert {:snooze, 30} = Call.text(ask(ctx))
      AI.assert_called(ctx.follow, site_id: ctx.site.id, outcome: :snoozed)
      assert usages(ctx.site.id) == []
    end

    # ReqLLM's Anthropic provider keeps no headers on an error (docs/ai.md, "What ReqLLM lacks", #270).
    test "on the Messages wire a slow down waits the default, since ReqLLM keeps no retry-after",
         ctx do
      stand_in = AI.stand_in!([{:status, 429, [{"retry-after", "7"}]}])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)

      assert {:snooze, 30} = Call.text(ask(ctx))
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
      assert sentence =~ "599"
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

  describe "the plugins around a call" do
    test "a plugin before the call stops it with its sentence", ctx do
      stand_in = AI.stand_in!([{:text, "Never"}])
      AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)
      :ok = plug_in(Call.before_event(), Stop)

      assert {:error, "No model calls on Sundays."} = Call.text(ask(ctx))
      refute_received {:ai_stand_in, _port, _seen}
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
