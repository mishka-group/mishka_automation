# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.ConformanceRecordedTest do
  @moduledoc """
  The whole conformance test (#263) against answers recorded from real providers: Claude Haiku
  5.5 on Anthropic's API, every check its model offers, and an OpenAI-compatible gateway
  (OpenCode Go) on both wires once its answers are recorded (its allowance was spent on
  2026-12-21, `TODO.md`). Every run replays `test/fixtures/ai/<provider>/conformance/` through
  the stand-in, so CI needs no key and no network.

  A recording run (`MISHKA_AI_RECORD=1`, `MISHKA_AI_TEST_ENV` naming the env file outside every
  repository) forwards each call once to the real provider and writes its fixture again,
  scrubbed of the key, the session id and the account ids: eight calls for Haiku, each with
  `max_tokens` 64, stopping at a usage limit or at $0.08. The last test reads every fixture for
  the shapes of keys (`MishkaCmsCore.Agent.SecretShapes`).
  """
  # Recording runs share one budget of real calls; the stand-in kind is not plugged in.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Conformance
  alias MishkaAutomation.AI.Conformance.Outcome
  alias MishkaAutomation.Model
  alias MishkaAutomation.Test.{AI, AIStandIn}
  alias MishkaCmsCore.Agent.SecretShapes

  @fixtures "test/fixtures/ai"
  @gateway_model "deepseek-v4.1-flash"

  # The fixtures each check's real calls answer with, in the order it makes them.
  @calls %{
    "text" => ["text"],
    "stream" => ["stream"],
    "typed_output" => ["typed_output"],
    "tool_call" => ["tool_call"],
    "thinking" => ["thinking"],
    "prompt_cache" => ["cache_write", "cache_read"],
    "tool_search" => ["tool_search"]
  }

  setup_all do
    if AI.recording?(), do: AIStandIn.real_budget(0.08)
    :ok
  end

  setup :automation_site

  setup do: %{env: AI.real_env()}

  defp secret(ctx, name), do: (AI.recording?() && ctx.env[name]) || "sk-test-recorded"

  # The stand-in's turns for every real call the test makes of `model_id`, each a fixture of
  # `folder`, forwarded to `address` in a recording run.
  defp turns(provider, model_id, folder, address, key) do
    {:ok, plugin} = MishkaAutomation.AI.Provider.fetch(provider.kind)

    for check <- Conformance.applying(provider, model_id, plugin.abilities(model_id)),
        name <- Map.get(@calls, MishkaAutomation.Plugins.key(check), []),
        do:
          AI.recorded(
            address,
            key,
            Path.join([@fixtures, folder, "conformance", name <> ".json"])
          )
  end

  defp asked(stand_in, count), do: for(_call <- 1..count, do: AI.assert_asked(stand_in))

  defp states(%Outcome{results: results}), do: Map.new(results, &{&1.key, &1.state})

  describe "Anthropic's API, Claude Haiku 5.5" do
    test "every check it offers passes, and the model and the provider are marked", ctx do
      stand_in = AI.stand_in!([])

      %{provider: provider, models: %{"claude-haiku-5-5" => model}} =
        AI.provider!(stand_in,
          actor: ctx.admin,
          tenant: ctx.site.id,
          kind: "anthropic",
          keys: [secret(ctx, "ANTHROPIC_API_KEY")],
          models: ["claude-haiku-5-5"],
          conformed: false
        )

      turns =
        turns(
          provider,
          "claude-haiku-5-5",
          "anthropic",
          "https://api.anthropic.com",
          "ANTHROPIC_API_KEY"
        )

      AIStandIn.add!(stand_in, turns)

      outcome = Conformance.run(provider, actor_id: ctx.admin.id, notify: fn _event -> :ok end)

      assert %{
               "text" => :passed,
               "usage" => :passed,
               "session_header" => :not_offered,
               "stream" => :passed,
               "typed_output" => :passed,
               "tool_call" => :passed,
               "thinking" => :passed,
               "prompt_cache" => :passed,
               "tool_search" => :passed,
               "refusal" => :not_offered
             } == states(outcome),
             inspect(outcome.results, pretty: true)

      assert %Outcome{outcome: :passed, tested: 1, passed: 1} = outcome

      requests = asked(stand_in, length(turns))
      assert length(requests) == 8
      assert Enum.all?(requests, &(&1.body["max_tokens"] <= 64))
      assert Enum.all?(requests, &(&1.body["model"] == "claude-haiku-5-5"))

      assert %Model{conformance_at: %DateTime{}} =
               Ash.get!(Model, model.id, authorize?: false, tenant: ctx.site.id)
    end
  end

  describe "an OpenAI-compatible gateway" do
    # Recorded once the gateway's 5-hour allowance is free (TODO.md, #256); the stand-in
    # scenarios of `conformance_test.exs` cover both wires until then.
    if !(File.exists?("test/fixtures/ai/opencode_go/anthropic/conformance/text.json") or
           AI.recording?()) do
      @describetag skip: "OpenCode Go answers not recorded yet"
    end

    for {wire, address} <- [
          anthropic: "OPENCODE_BASE_URL",
          openai_chat: "OPENCODE_OPENAI_BASE_URL"
        ] do
      test "passes on the #{wire} wire with its session header", ctx do
        wire = unquote(wire)
        address = unquote(address)
        stand_in = AI.stand_in!([])

        %{provider: provider} =
          AI.provider!(stand_in,
            actor: ctx.admin,
            tenant: ctx.site.id,
            wire: wire,
            keys: [secret(ctx, "OPENCODE_API_KEY")],
            models: [@gateway_model],
            session_header: "x-opencode-session",
            conformed: false
          )

        folder = Path.join("opencode_go", Atom.to_string(wire))

        AIStandIn.add!(
          stand_in,
          turns(provider, @gateway_model, folder, address, "OPENCODE_API_KEY")
        )

        outcome = Conformance.run(provider, actor_id: ctx.admin.id, notify: fn _event -> :ok end)

        assert %Outcome{outcome: :passed} = outcome, inspect(outcome.results, pretty: true)
        assert states(outcome)["session_header"] == :passed
      end
    end
  end

  test "no recorded fixture holds a key" do
    leaks =
      for path <- Path.wildcard(Path.join(@fixtures, "**/*.json")),
          token <- path |> File.read!() |> String.split(~r/[^A-Za-z0-9_\-]+/),
          SecretShapes.secret_shaped?(token),
          do: {path, String.slice(token, 0, 6) <> "…"}

    assert leaks == []
    assert Path.wildcard(Path.join(@fixtures, "anthropic/conformance/*.json")) != []
  end
end
