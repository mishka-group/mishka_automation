# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepsRecordedTest do
  @moduledoc """
  The one-call AI steps (#259) against answers recorded from Anthropic's API (Claude Haiku 5.5):
  each step once, its prompt and its typed output as a real model answers them, read back as the
  step's outcome and output.

  Every run replays `test/fixtures/ai/anthropic/step_*.json` through the stand-in provider, with
  no key and no network. A recording run (`MISHKA_AI_RECORD=1`, `MISHKA_AI_TEST_ENV` naming the
  env file outside the repository) forwards each step's one call to the real API and writes its
  fixture again, scrubbed: three calls, `max_tokens` 64, effort low, stopped at $0.05. A step
  that would ask a second time (an answer that did not fit) finds no turn left, so a recording
  run never makes a fourth call.
  """
  # Recording runs share one budget of real calls.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.StepType.{Classify, Extract, Generate}
  alias MishkaAutomation.Test.{AI, AIStandIn, StepTypeCase}

  @fixtures "test/fixtures/ai/anthropic"

  setup_all do
    if AI.recording?(), do: AIStandIn.real_budget(0.05)
    :ok
  end

  setup :automation_site

  setup do
    env = AI.real_env()
    %{key: (AI.recording?() && env["ANTHROPIC_API_KEY"]) || "sk-test-recorded"}
  end

  defp haiku!(ctx, fixture) do
    turn =
      AI.recorded("https://api.anthropic.com", "ANTHROPIC_API_KEY", Path.join(@fixtures, fixture))

    stand_in = AI.stand_in!([turn])

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      kind: "anthropic",
      keys: [ctx.key],
      models: ["claude-haiku-5-5"],
      fallback: false,
      effort: :low
    )

    stand_in
  end

  defp run(ctx, module, settings, data) do
    {:ok, built} =
      MishkaAutomation.Plugins.values(module).settings.builder(
        Map.put(settings, "max_tokens", 64)
      )

    context = StepTypeCase.context(site_id: ctx.site.id, actor: ctx.admin, step_id: "recorded")
    module.run(%{settings: built, input: data}, context)
  end

  test "Write with a model: a short text", ctx do
    haiku!(ctx, "step_generate.json")

    assert {:ok, %{outcome: "ok", output: output, log: [line]}} =
             run(ctx, Generate, %{"prompt" => "Reply with the single word: {{input.word}}"}, %{
               "input" => %{"word" => "ready"}
             })

    assert output["text"] =~ ~r/ready/i
    assert output["model"] == "claude-haiku-5-5"
    assert output["usage"]["tokens_out"] > 0
    assert line.message =~ "claude-haiku-5-5"
  end

  test "Read fields with a model: the order and its total, typed", ctx do
    haiku!(ctx, "step_extract.json")

    settings = %{
      "prompt" => "{{input.mail}}",
      "fields" => [
        %{"name" => "order", "kind" => "text", "help" => "The order's number."},
        %{"name" => "total", "kind" => "number", "help" => "The sum to pay."}
      ]
    }

    assert {:ok, %{outcome: "ok", output: output}} =
             run(ctx, Extract, settings, %{
               "input" => %{"mail" => "Order A-17: please pay 42.50."}
             })

    assert output["order"] =~ "A-17"
    assert output["total"] == 42.5
  end

  # Its first recording was refused (400: Anthropic's output format takes no `minimum` or
  # `maximum` on an integer, now left out); it is recorded again with #263's run (TODO.md).
  @tag skip:
         (not File.exists?("test/fixtures/ai/anthropic/step_classify.json") and
            not MishkaAutomation.Test.AI.recording?()) &&
           "Sort with a model's answer not recorded yet"
  test "Sort with a model: one of the labels, why and how sure", ctx do
    haiku!(ctx, "step_classify.json")

    settings = %{
      "prompt" => "{{input.message}}",
      "labels" => [
        %{"key" => "refund", "means" => "The customer wants their money back."},
        %{"key" => "question", "means" => "The customer asks something else."}
      ]
    }

    assert {:ok, %{outcome: "refund", output: output}} =
             run(ctx, Classify, settings, %{"input" => %{"message" => "I want my money back."}})

    assert output["label"] == "refund"
    assert output["confidence"] in 0..100
    assert byte_size(output["why"]) > 0
  end
end
