# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepsRecordedTest do
  @moduledoc """
  The one-call AI steps (#259) against answers recorded from real providers: each step once on
  Anthropic's API (Claude Haiku 5.5), and Classify, Generate with notes and Answer from notes on OpenCode Go's
  `deepseek-v4.1-flash` on both its wires (Anthropic's and OpenAI's), its prompt and its typed
  output as a real model answers them, read back as the step's outcome and output.

  Every run replays `test/fixtures/ai/anthropic/step_*.json` and
  `test/fixtures/ai/opencode_go/<wire>/step_*.json` through the stand-in provider, with no key
  and no network. A recording run (`MISHKA_AI_RECORD=1`, `MISHKA_AI_TEST_ENV` naming the env file
  outside the repository) forwards each step's one call to the real API and writes its fixture
  again, scrubbed: one call a test, `max_tokens` 64 (300 for an answer), effort low, stopped at $0.05. A step that
  would ask a second time (an answer that did not fit) finds no turn left, so a recording run
  never makes more calls than it has tests.

  On OpenCode Go's chat-completions wire `deepseek-v4.1-flash` thinks before it answers, and its
  thinking counts in `max_tokens`: with 64 tokens and no effort it thought until the cap and
  answered nothing (`openai_chat/thought_only.json`, recorded 2026-12-21, read by `call_test.exs`).
  The call now sends it effort low and room for its thinking, and it answers the label.
  """
  # Recording runs share one budget of real calls.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.StepType.{Answer, Classify, Extract, Generate}
  alias MishkaAutomation.Test.{AI, AIStandIn, GoGateway, StepTypeCase}

  @fixtures "test/fixtures/ai/anthropic"
  @gateway "test/fixtures/ai/opencode_go"
  @gateway_model "deepseek-v4.1-flash"

  setup_all do
    if AI.recording?(), do: AIStandIn.real_budget(0.05)
    :ok
  end

  setup :automation_site

  setup do
    env = AI.real_env()

    %{
      key: (AI.recording?() && env["ANTHROPIC_API_KEY"]) || "sk-test-recorded",
      gateway_key: (AI.recording?() && env["OPENCODE_API_KEY"]) || "sk-test-recorded"
    }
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

  # OpenCode Go on `wire`, its address the env file's line `address` in a recording run; each
  # of `turns` a fixture's name, or a stand-in's own turn.
  defp gateway!(ctx, wire, address, turns) do
    plug_in("automation:models", GoGateway.Models)

    stand_in =
      turns
      |> Enum.map(fn
        fixture when is_binary(fixture) ->
          AI.recorded(
            address,
            "OPENCODE_API_KEY",
            Path.join([@gateway, Atom.to_string(wire), fixture])
          )

        turn ->
          turn
      end)
      |> AI.stand_in!()

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      kind: "test.opencode_go",
      wire: wire,
      keys: [ctx.gateway_key],
      models: [@gateway_model],
      session_header: "x-opencode-session",
      fallback: false,
      effort: :low
    )

    stand_in
  end

  defp run(ctx, module, settings, data) do
    {:ok, built} =
      MishkaAutomation.Plugins.values(module).settings.builder(
        Map.put_new(settings, "max_tokens", 64)
      )

    context = StepTypeCase.context(site_id: ctx.site.id, actor: ctx.admin, step_id: "recorded")
    module.run(%{settings: built, input: data}, context)
  end

  test "Generate: a short text", ctx do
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

  test "Extract: the order and its total, typed", ctx do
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

  defp sort(ctx) do
    settings = %{
      "prompt" => "{{input.message}}",
      "labels" => [
        %{"key" => "refund", "means" => "The customer wants their money back."},
        %{"key" => "question", "means" => "The customer asks something else."}
      ]
    }

    run(ctx, Classify, settings, %{"input" => %{"message" => "I want my money back."}})
  end

  defp sorts_a_refund(ctx, model) do
    assert {:ok, %{outcome: "refund", output: output, log: [_one_call]}} = sort(ctx)

    assert output["label"] == "refund"
    assert output["confidence"] in 0..100
    assert byte_size(output["why"]) > 0
    assert output["model"] == model
  end

  test "Classify: one of the labels, why and how sure", ctx do
    haiku!(ctx, "step_classify.json")
    sorts_a_refund(ctx, "claude-haiku-5-5")
  end

  # On the Messages wire ReqLLM sends the effort as a thinking budget, with `max_tokens` raised
  # above it, so the step's 64 tokens stay the answer's.
  test "Classify on OpenCode Go's anthropic wire, #{@gateway_model}: a thinking budget",
       ctx do
    stand_in = gateway!(ctx, :anthropic, "OPENCODE_BASE_URL", ["step_classify.json"])
    sorts_a_refund(ctx, @gateway_model)

    %{body: body} = AI.assert_asked(stand_in)
    assert %{"type" => "enabled", "budget_tokens" => budget} = body["thinking"]
    assert body["max_tokens"] > budget
  end

  # On the chat-completions wire the model's thinking counts in `max_tokens`: the call sends effort
  # low and room for the thinking above the step's 64 tokens, and the model answers the label.
  test "Classify on OpenCode Go's openai_chat wire, #{@gateway_model}: room for its thinking",
       ctx do
    stand_in =
      gateway!(ctx, :openai_chat, "OPENCODE_OPENAI_BASE_URL", ["step_classify.json"])

    sorts_a_refund(ctx, @gateway_model)

    %{body: body} = AI.assert_asked(stand_in)
    assert body["reasoning_effort"] == "low"
    assert (body["max_tokens"] || body["max_completion_tokens"]) == 64 + 1024
  end

  describe "Generate with the notes and lessons it read (#314, recorded 2026-12-23), #{@gateway_model}" do
    @given %{
      "lessons" => [
        %{
          "title" => "Reviewer said: end every reply with the words The Mug Shop",
          "text" => "End every reply with the words: The Mug Shop"
        }
      ],
      "notes" => [
        %{
          "title" => "Refund rules",
          "text" => "A mug may be sent back within 30 days of delivery.",
          "from" => "a note for the whole site"
        }
      ]
    }

    for {wire, address} <- [
          anthropic: "OPENCODE_BASE_URL",
          openai_chat: "OPENCODE_OPENAI_BASE_URL"
        ] do
      test "answers from the note and as the lesson says, on the #{wire} wire", ctx do
        gateway!(ctx, unquote(wire), unquote(address), ["step_generate_notes.json"])

        settings = %{
          "prompt" => "Write a reply of one or two sentences to: {{input.question}}",
          "notes" => %{"on" => true, "given" => @given},
          "max_tokens" => 200
        }

        assert {:ok, %{outcome: "ok", output: %{"text" => text}}} =
                 run(ctx, Generate, settings, %{
                   "input" => %{"question" => "How long do I have to send a mug back?"}
                 })

        assert text =~ "30 days"
        assert text =~ "The Mug Shop"
      end
    end
  end

  describe "Answer from notes on OpenCode Go (#313, recorded 2026-12-22), #{@gateway_model}" do
    @notes [
      {"Refund rules",
       "A mug may be sent back within 30 days of delivery. The refund is paid to the same card within five working days."},
      {"Sales", "A mug sold in a sale can be exchanged, but its price is not paid back."},
      {"Opening hours", "The shop answers the phone from Monday to Friday, nine to five."}
    ]

    defp answer(ctx, question) do
      hits =
        for {{title, passage}, at} <- Enum.with_index(@notes, 1),
            do: %{
              "title" => title,
              "passage" => passage,
              "note_id" => "note-#{at}",
              "cite" => %{"version" => 1}
            }

      settings = %{
        "question" => "{{input.question}}",
        "sources" => "{{steps.find.output.hits}}",
        "max_tokens" => 300
      }

      run(ctx, Answer, settings, %{
        "input" => %{"question" => question},
        "steps" => %{"find" => %{"output" => %{"hits" => hits}}}
      })
    end

    for {wire, address} <- [
          anthropic: "OPENCODE_BASE_URL",
          openai_chat: "OPENCODE_OPENAI_BASE_URL"
        ] do
      test "each sentence names the notes that say it, on the #{wire} wire", ctx do
        gateway!(ctx, unquote(wire), unquote(address), ["step_answer.json"])
        question = "How long do I have to send a mug back, and what if I bought it in a sale?"

        assert {:ok, %{outcome: "answered", output: output, log: [_one_call]}} =
                 answer(ctx, question)

        assert output["answer"] =~ "30 days"
        assert Enum.map(output["cited"], & &1["n"]) == [1, 2]
        assert output["removed"] == 0
        for sentence <- output["sentences"], do: refute(sentence["text"] =~ ~r/\[\d/)
      end

      test "a question the notes do not hold is no answer, on the #{wire} wire", ctx do
        gateway!(ctx, unquote(wire), unquote(address), ["step_answer_none.json"])

        assert {:ok, %{outcome: "no_answer", output: output, log: [_one_call]}} =
                 answer(ctx, "Do you also sell tea pots?")

        assert output["cited"] == []
      end
    end

    test "the answer is in the language of the question", ctx do
      gateway!(ctx, :openai_chat, "OPENCODE_OPENAI_BASE_URL", ["step_answer_ar.json"])

      assert {:ok, %{outcome: "answered", output: output}} =
               answer(ctx, "كم يومًا لدي لإرجاع الكوب؟")

      assert output["answer"] =~ ~r/\p{Arabic}/u
      assert output["answer"] =~ ~r/30|٣٠/u
      assert 1 in Enum.map(output["cited"], & &1["n"])
    end
  end
end
