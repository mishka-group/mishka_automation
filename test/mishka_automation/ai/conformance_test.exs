# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.ConformanceTest do
  @moduledoc """
  The conformance test (#263) on the stand-in provider: each check passes, fails with its
  sentence, or is not offered; a slow down stops it; the marks land on the model and the
  provider; every call keeps its usage row; a model added by hand takes a job only once it
  passed; and the test kit refuses an env file of real keys inside the project.
  """
  # The stand-in kind is plugged in on a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Conformance
  alias MishkaAutomation.AI.Conformance.Outcome
  alias MishkaAutomation.{Events, ModelJob, ModelProvider, Usage}
  alias MishkaAutomation.Settings.Providers
  alias MishkaAutomation.Test.{AI, AIProviderCase, AIStandIn}
  alias Mix.Tasks.MishkaAutomation.Ai.Record

  defmodule LongInput do
    @moduledoc false
    use MishkaAutomation.AI.Conformance.Check,
      key: "test.long_input",
      label: "A long input",
      summary: "It reads a long input and answers.",
      order: 90

    alias MishkaAutomation.AI.Conformance

    @impl true
    def applies?(%{provider: %{kind: kind}}), do: kind == "test.ai_stand_in"

    @impl true
    def run(ctx) do
      ctx
      |> Conformance.ask(:text, String.duplicate("A long line. ", 50) <> "Reply: ok")
      |> Conformance.judged(fn
        %{text: "ok"} -> {:passed, "It read the long input."}
        _answer -> {:failed, "It did not read the long input."}
      end)
    end

    @impl true
    def stand_in(_facts), do: [{:text, "ok"}]
  end

  defmodule LongInputs do
    @moduledoc false
    def call(%{modules: modules} = data), do: {:reply, %{data | modules: modules ++ [LongInput]}}
  end

  # Another tester on "automation:models:test", ahead of the built-in one: it tells the test
  # process it was asked and says the provider was tested, so the built-in runner does not run.
  defmodule Elsewhere do
    @moduledoc false
    def call(%{provider: provider, tested?: false} = data) do
      send(Process.whereis(:conformance_probe), {:tested_elsewhere, provider.id, data.actor_id})
      {:reply, %{data | tested?: true}}
    end

    def call(data), do: {:reply, data}
  end

  setup :automation_site

  setup ctx do
    AI.plug_stand_in()
    %{opts: [actor: ctx.admin, tenant: ctx.site.id]}
  end

  defp provider!(ctx, opts) do
    stand_in = AI.stand_in!([])

    made =
      AI.provider!(
        stand_in,
        [
          actor: ctx.admin,
          tenant: ctx.site.id,
          kind: :stand_in,
          models: ["stand-in-small"],
          prices: %{"stand-in-small" => {Decimal.new("1"), Decimal.new("5")}},
          conformed: false
        ] ++ opts
      )

    Map.put(made, :stand_in, stand_in)
  end

  defp run(ctx, provider) do
    test = self()
    Conformance.run(provider, actor_id: ctx.admin.id, notify: &send(test, {:told, &1}))
  end

  defp reread(record, ctx),
    do: Ash.get!(record.__struct__, record.id, authorize?: false, tenant: ctx.site.id)

  defp states(%Outcome{results: results}), do: Map.new(results, &{&1.key, &1.state})

  describe "on the stand-in" do
    test "no chat at the address is read from the status, not from the provider's words", ctx do
      for {status, chat?} <- [{404, false}, {405, false}, {501, false}, {400, true}] do
        %{provider: provider, stand_in: stand_in} = provider!(ctx, [])
        said = {:status, status, [], "The provider answered 404: Not here."}
        AIStandIn.add!(stand_in, List.duplicate(said, 20))

        %Outcome{outcome: :failed, results: [text | _others]} = run(ctx, provider)
        assert %{key: "text", state: :failed, chat?: ^chat?} = text
        assert text.sentence =~ "It answers no chat at this address" != chat?
      end
    end

    test "every check passes, the marks land and each call keeps its usage row", ctx do
      %{provider: provider, models: %{"stand-in-small" => model}, stand_in: stand_in} =
        provider!(ctx, session_header: "x-session")

      AIStandIn.add!(stand_in, AI.conformance_turns(provider, "stand-in-small"))
      ref = :telemetry_test.attach_event_handlers(self(), [Conformance.checked_event()])

      assert %Outcome{outcome: :passed, tested: 1, passed: 1} = outcome = run(ctx, provider)

      assert states(outcome) == %{
               "text" => :passed,
               "usage" => :passed,
               "session_header" => :passed,
               "stream" => :passed,
               "typed_output" => :passed,
               "tool_call" => :passed,
               "thinking" => :passed,
               "prompt_cache" => :passed,
               "tool_search" => :passed,
               "refusal" => :passed
             }

      assert_received {:told, {:step, :key}}
      assert_received {:told, {:step, :models}}
      assert_received {:told, {:step, :conformance}}
      assert_received {:told, {:checked, %{key: "text", state: :passed}}}
      assert_received {:told, {:ended, %Outcome{outcome: :passed}}}

      assert_received {[:mishka_cms, :automation_ai, :conformance, :checked], ^ref, %{count: 1},
                       %{check: "tool_search", state: :passed, model: "stand-in-small"}}

      model = reread(model, ctx)
      assert %DateTime{} = model.conformance_at
      assert length(model.checks) == 10
      assert %{"key" => "text", "state" => "passed"} = hd(model.checks)

      provider = reread(provider, ctx)
      assert %DateTime{} = provider.conformance_at
      assert %{"outcome" => "passed", "tested" => 1, "passed" => 1} = provider.last_test
      assert provider.testing_at == nil

      # Nine calls: text, stream, typed output, a tool, thinking, the cache twice, tool search,
      # the refusal; usage and the session header read the text's answer.
      usages = Ash.read!(Usage, authorize?: false, tenant: ctx.site.id, page: false)
      assert length(usages) == 9

      assert Enum.all?(
               usages,
               &(&1.model == "stand-in-small" and &1.started_by_id == ctx.admin.id)
             )

      assert Enum.count(usages, & &1.refused) == 1
    end

    test "a check the model does not offer is not offered, never failed", ctx do
      stand_in = AI.stand_in!([])

      %{provider: provider, models: %{"plain" => model}} =
        AI.provider!(stand_in,
          actor: ctx.admin,
          tenant: ctx.site.id,
          models: ["plain"],
          conformed: false
        )

      AIStandIn.add!(stand_in, AI.conformance_turns(provider, "plain"))

      assert %Outcome{outcome: :passed} = outcome = run(ctx, provider)

      assert states(outcome) == %{
               "text" => :passed,
               "usage" => :passed,
               "session_header" => :not_offered,
               "stream" => :passed,
               "typed_output" => :not_offered,
               "tool_call" => :not_offered,
               "thinking" => :not_offered,
               "prompt_cache" => :not_offered,
               "tool_search" => :not_offered,
               "refusal" => :not_offered
             }

      %{body: %{"max_tokens" => 64}} = AI.assert_asked(stand_in)
      usage = Enum.find(outcome.results, &(&1.key == "usage"))
      assert unmarked(usage.sentence) =~ "No price is known for it"
      assert %DateTime{} = reread(model, ctx).conformance_at
    end

    test "a check that fails says why, and the model cannot take a job", ctx do
      %{provider: provider, models: %{"stand-in-small" => model}, stand_in: stand_in} =
        provider!(ctx, [])

      turns =
        provider
        |> AI.conformance_turns("stand-in-small")
        |> Enum.map(fn
          {:object, _place} -> {:object, %{"city" => "Paris", "country" => ""}}
          turn -> turn
        end)

      AIStandIn.add!(stand_in, turns)

      assert %Outcome{outcome: :failed, tested: 1, passed: 0} = outcome = run(ctx, provider)
      assert states(outcome)["typed_output"] == :failed

      assert unmarked(outcome.sentence) ==
               ~s(0 of 1 models passed. stand-in-small did not pass "Typed output": Its answer left the shape empty. A model that did not pass cannot take a job.)

      model = reread(model, ctx)
      assert model.conformance_at == nil
      assert %{"state" => "failed"} = Enum.find(model.checks, &(&1["key"] == "typed_output"))
      assert reread(provider, ctx).conformance_at == nil

      assert {:error, error} =
               ModelJob
               |> Ash.Changeset.for_create(:set, %{job: "default", model_id: model.id}, ctx.opts)
               |> Ash.create()

      assert Enum.any?(
               error.errors,
               &(unmarked(&1.message) =~ "has not passed its conformance test")
             )
    end

    test "a model added by hand takes a job once it passed", ctx do
      %{provider: provider, models: %{"stand-in-small" => model}, stand_in: stand_in} =
        provider!(ctx, [])

      set = fn ->
        ModelJob
        |> Ash.Changeset.for_create(:set, %{job: "default", model_id: model.id}, ctx.opts)
        |> Ash.create()
      end

      assert {:error, _untested} = set.()
      AIStandIn.add!(stand_in, AI.conformance_turns(provider, "stand-in-small"))
      assert %Outcome{outcome: :passed} = run(ctx, provider)
      assert {:ok, %ModelJob{}} = set.()
    end

    test "a provider that asks to slow down stops the test and the model keeps what it had",
         ctx do
      %{provider: provider, models: %{"stand-in-small" => model}, stand_in: stand_in} =
        provider!(ctx, wire: :openai_chat)

      AIStandIn.add!(stand_in, [{:status, 429, [{"retry-after", "7"}]}])

      assert %Outcome{outcome: :stopped, tested: 0} = outcome = run(ctx, provider)

      assert unmarked(outcome.sentence) ==
               "The provider asked to slow down. Test it again in 7 seconds."

      model = reread(model, ctx)
      assert model.conformance_at == nil and model.checks == []
      assert %{"outcome" => "stopped"} = reread(provider, ctx).last_test
      refute_received {:told, {:checked, _result}}
    end

    test "a refused key stops the test at its first call; the other checks and models wait",
         ctx do
      %{provider: provider, models: models, stand_in: stand_in} =
        provider!(ctx, wire: :openai_chat, models: ["stand-in-small", "stand-in-large"])

      AIStandIn.add!(stand_in, [{:status, 401}])

      assert %Outcome{outcome: :stopped, tested: 0} = outcome = run(ctx, provider)

      assert unmarked(outcome.sentence) ==
               "The provider refused the key. Replace the key, then test it again."

      assert_received {:ai_stand_in, _port, _first}
      refute_received {:ai_stand_in, _port, _second}
      refute_received {:told, {:checked, _result}}

      for {_id, model} <- models, do: assert(reread(model, ctx).checks == [])
      assert %{"outcome" => "stopped"} = reread(provider, ctx).last_test
    end

    test "a provider with no key fails before any call", ctx do
      %{provider: provider} = provider!(ctx, keys: [])

      assert %Outcome{outcome: :failed} = outcome = run(ctx, provider)
      assert unmarked(outcome.sentence) == "It has no key to test."
      refute_received {:ai_stand_in, _port, _seen}
      assert_received {:told, {:step, :key}}
      refute_received {:told, {:step, :models}}
    end

    test "a model removed while it is tested ends the test, not the job", ctx do
      %{provider: provider, stand_in: stand_in, models: %{"stand-in-small" => model}} =
        provider!(ctx, [])

      AIStandIn.add!(stand_in, AI.conformance_turns(provider, "stand-in-small"))

      remove = fn
        {:checked, %{key: "text"}} -> assert :ok = MishkaAutomation.remove_model(model, ctx.opts)
        _event -> :ok
      end

      assert %Outcome{tested: 1} =
               Conformance.run(provider, actor_id: ctx.admin.id, notify: remove)

      assert Providers.find(ctx.site.id, provider.slug).models == []
    end

    test "a provider with every model off has nothing to test", ctx do
      %{provider: provider, models: %{"stand-in-small" => model}} = provider!(ctx, [])

      model
      |> Ash.Changeset.for_update(:update, %{off: true}, ctx.opts)
      |> Ash.update!()

      assert %Outcome{outcome: :failed, tested: 0} = outcome = run(ctx, provider)
      assert unmarked(outcome.sentence) == "It has no model that is on to test."
    end
  end

  describe "the checks as a plugin kind" do
    test "they run in their order, the core's ten" do
      assert Enum.map(Conformance.checks(), &MishkaAutomation.Plugins.key/1) ==
               ~w(text usage session_header stream typed_output tool_call thinking prompt_cache tool_search refusal)
    end

    test "a provider plugin adds its own check, run after the core's and kept on the model",
         ctx do
      plug_in(:ai_conformance, LongInputs)

      %{provider: provider, models: %{"stand-in-small" => model}, stand_in: stand_in} =
        provider!(ctx, [])

      AIStandIn.add!(stand_in, AI.conformance_turns(provider, "stand-in-small"))

      assert %Outcome{outcome: :passed} = outcome = run(ctx, provider)
      assert %{key: "test.long_input", state: :passed} = List.last(outcome.results)

      assert %{"state" => "passed", "sentence" => "It read the long input."} =
               Enum.find(reread(model, ctx).checks, &(&1["key"] == "test.long_input"))
    end
  end

  describe "the event that runs the test" do
    test "\"Test it\" queues a job, and the job hands the provider to the tester plugged in",
         ctx do
      Process.register(self(), :conformance_probe)
      plug_in(Events.model_test(), Elsewhere, %{priority: 10})
      %{provider: provider} = provider!(ctx, [])
      id = provider.id

      assert {:ok, %ModelProvider{testing_at: %DateTime{}}} =
               Providers.test(ctx.admin, Providers.find(ctx.site.id, provider.slug))

      assert {:error, sentence} =
               Providers.test(ctx.admin, Providers.find(ctx.site.id, provider.slug))

      assert unmarked(sentence) =~ "still running"

      assert %{success: 1} = Oban.drain_queue(queue: :automation)
      assert_received {:tested_elsewhere, ^id, actor_id}
      assert actor_id == ctx.admin.id
      assert %ModelProvider{testing_at: nil} = reread(provider, ctx)
    end

    test "refuses a model of another provider, for a site admin and a master, with one count",
         ctx do
      %{provider: provider, models: %{"stand-in-small" => mine}} = provider!(ctx, [])
      %{models: %{"gpt-5.5" => theirs}} = model_provider!("openai", ~w(gpt-5.5), ctx.opts)

      for actor <- [ctx.admin, MishkaCmsCore.Test.Admin.create_admin("master288@example.com")] do
        assert {:error, sentence} =
                 Providers.test(actor, Providers.find(ctx.site.id, provider.slug), [
                   mine.id,
                   theirs.id
                 ])

        assert unmarked(sentence) == "Pick a model of this provider."
      end

      assert %ModelProvider{testing_at: nil, testing_models: nil} = reread(provider, ctx)
      found = Providers.find(ctx.site.id, provider.slug)

      {answer, sources} = queries(fn -> Providers.test(ctx.admin, found, [mine.id, mine.id]) end)
      assert {:ok, %ModelProvider{testing_models: [id]}} = answer
      assert id == mine.id
      assert Enum.count(sources, &(&1 == "mishka_automation_models")) == 1
    end
  end

  describe "the env file of real keys" do
    test "is refused inside the project and taken outside it" do
      root = File.cwd!()

      assert_raise ArgumentError, ~r/inside the project/, fn ->
        AI.env_path!(Path.join(root, "ai-test.env"), root)
      end

      assert_raise ArgumentError, fn -> AI.env_path!("test/../ai-test.env", root) end
      assert AI.env_path!("/elsewhere/ai-test.env", root) == "/elsewhere/ai-test.env"
    end

    test "the recorder refuses one inside the project, or none, and hands the tests its path only" do
      assert_raise Mix.Error, ~r/Set MISHKA_AI_TEST_ENV/, fn -> Record.command([], nil) end

      assert_raise ArgumentError, ~r/inside the project/, fn ->
        Record.command([], "ai-test.env")
      end

      assert {"mix", ["test", "test/a_recorded_test.exs"], env} =
               Record.command(["test/a_recorded_test.exs"], "/elsewhere/ai-test.env")

      assert env == [
               {"MIX_ENV", "test"},
               {"MISHKA_AI_RECORD", "1"},
               {"MISHKA_AI_TEST_ENV", "/elsewhere/ai-test.env"}
             ]
    end
  end

  describe "the provider case's contract" do
    test "runs every check for a provider plugin's author on the stand-in", ctx do
      stand_in = AI.stand_in!([])

      assert %Outcome{outcome: :passed, passed: 1} =
               AIProviderCase.conformance!(stand_in,
                 actor: ctx.admin,
                 tenant: ctx.site.id,
                 kind: :stand_in,
                 models: ["stand-in-small"],
                 prices: %{"stand-in-small" => {Decimal.new("1"), Decimal.new("5")}}
               )
    end
  end

  test "a test asked over fifteen minutes ago counts as ended" do
    refute ModelProvider.testing?(%{testing_at: nil})
    assert ModelProvider.testing?(%{testing_at: DateTime.utc_now()})
    refute ModelProvider.testing?(%{testing_at: DateTime.add(DateTime.utc_now(), -901)})
  end
end
