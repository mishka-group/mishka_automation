# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.CallRecordedTest do
  @moduledoc """
  The model call (#256) against answers recorded from real providers: an OpenAI-compatible
  gateway (OpenCode Go) on both its wires, as text and as a stream, with its extra headers and
  its session header; and Anthropic's API, where the Claude API rules show: adaptive thinking
  with the job's effort, typed output through `output_config.format`, and a cache read on a
  repeated prefix.

  Every run replays the fixtures of `test/fixtures/ai/` through the stand-in provider, so it
  needs no key and no network. A recording run (`MISHKA_AI_RECORD=1`, and `MISHKA_AI_TEST_ENV`
  naming the env file outside the repository) forwards each call to the real provider, once,
  and writes the fixture again, scrubbed of the key, the session id and the account ids; its
  calls are tiny (`max_tokens` at most 64, except the one typed answer of a model that thinks),
  Claude Haiku 5.5 only, and stop at a usage limit or at $0.05.
  """
  # Recording runs share one budget of real calls; the stand-in kind is not plugged in.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Call
  alias MishkaAutomation.AI.Call.Answer
  alias MishkaAutomation.Test.{AI, AIStandIn}

  @fixtures "test/fixtures/ai"
  @gateway_model "deepseek-v4.1-flash"

  defmodule Verdict do
    @moduledoc false
    use GuardedStruct

    guardedstruct do
      field :label, String.t(), enforce: true, derives: "validate(string, min_len=1)"
      field :score, integer(), enforce: true, derives: "validate(integer)"
    end
  end

  setup_all do
    if AI.recording?(), do: AIStandIn.real_budget(0.05)
    :ok
  end

  setup :automation_site

  setup do: %{follow: AI.follow_calls(), env: AI.real_env()}

  defp secret(ctx, name), do: (AI.recording?() && ctx.env[name]) || "sk-test-recorded"

  defp gateway!(ctx, wire, turn) do
    stand_in = AI.stand_in!([turn])

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      wire: wire,
      keys: [secret(ctx, "OPENCODE_API_KEY")],
      models: [@gateway_model],
      fallback: false,
      headers: %{"x-mishka-test" => "recorded"},
      session_header: "x-opencode-session"
    )

    stand_in
  end

  defp ask(ctx, attrs),
    do:
      Map.merge(
        %{
          site_id: ctx.site.id,
          job: "default",
          run_id: "11111111-2222-4333-8444-555555555555",
          step_id: "recorded",
          messages: [%{role: "user", content: "Reply with the single word: ready"}],
          max_tokens: 64
        },
        attrs
      )

  defp gateway_turn(wire, name) do
    address = if wire == :openai_chat, do: "OPENCODE_OPENAI_BASE_URL", else: "OPENCODE_BASE_URL"
    AI.recorded(address, "OPENCODE_API_KEY", Path.join([@fixtures, "opencode_go", name]))
  end

  defp assert_gateway_headers(stand_in, wire) do
    asked = AI.assert_asked(stand_in)
    assert asked.wire == wire
    assert asked.headers["x-opencode-session"] == "11111111-2222-4333-8444-555555555555:recorded"
    assert asked.headers["x-mishka-test"] == "recorded"
    assert asked.headers["user-agent"] =~ ~r{^mishka-automation/}
    assert asked.body["model"] == @gateway_model
    asked
  end

  describe "an OpenAI-compatible gateway" do
    # Recorded once the gateway's 5-hour allowance is free (TODO.md, #256); until then the
    # stand-in scenarios of `call_test.exs` cover both wires with headers and a session id.
    if !(File.exists?("test/fixtures/ai/opencode_go/messages_text.json") or AI.recording?()) do
      @describetag skip: "OpenCode Go answers not recorded yet"
    end

    test "answers text on the Messages wire, with its headers and the step's session id", ctx do
      stand_in = gateway!(ctx, :anthropic, gateway_turn(:anthropic, "messages_text.json"))

      assert {:ok, %Answer{text: text, model: @gateway_model} = answer} = Call.text(ask(ctx, %{}))
      assert text =~ ~r/ready/i
      assert answer.usage.tokens_in > 0 and answer.usage.tokens_out > 0
      assert %{"x-api-key" => _key} = assert_gateway_headers(stand_in, :anthropic).headers
    end

    test "answers text on the chat-completions wire", ctx do
      stand_in = gateway!(ctx, :openai_chat, gateway_turn(:openai_chat, "chat_text.json"))

      assert {:ok, %Answer{text: text} = answer} = Call.text(ask(ctx, %{}))
      assert text =~ ~r/ready/i
      assert answer.usage.tokens_in > 0

      assert %{"authorization" => "Bearer " <> _key} =
               assert_gateway_headers(stand_in, :openai_chat).headers
    end

    test "streams on both wires: the pieces, then the whole answer with its usage", ctx do
      for {wire, name} <- [anthropic: "messages_stream.json", openai_chat: "chat_stream.json"] do
        stand_in = gateway!(ctx, wire, gateway_turn(wire, name))
        test = self()

        assert {:ok, %Answer{text: text} = answer} =
                 Call.stream(ask(ctx, %{}), on_chunk: &send(test, {:piece, wire, &1}))

        assert text =~ ~r/ready/i
        assert answer.usage.tokens_out > 0
        assert_received {:piece, ^wire, _first}
        assert %{body: %{"stream" => true}} = assert_gateway_headers(stand_in, wire)
      end
    end
  end

  describe "Anthropic's API" do
    setup ctx do
      %{key: secret(ctx, "ANTHROPIC_API_KEY")}
    end

    defp anthropic!(ctx, model, turns, opts \\ []) do
      stand_in = AI.stand_in!(turns)

      AI.provider!(
        stand_in,
        [
          actor: ctx.admin,
          tenant: ctx.site.id,
          kind: "anthropic",
          keys: [ctx.key],
          models: [model],
          fallback: false
        ] ++ opts
      )

      stand_in
    end

    defp anthropic_turn(name),
      do:
        AI.recorded(
          "https://api.anthropic.com",
          "ANTHROPIC_API_KEY",
          Path.join([@fixtures, "anthropic", name])
        )

    # Over the 512 tokens Claude Haiku 5.5 caches at least, the same on every call.
    defp long_system,
      do:
        Enum.map_join(1..90, "\n", fn n ->
          "Rule #{n}: answer in one short word, stay polite, and never repeat the question."
        end)

    test "a repeated prefix is read from the cache the second time", ctx do
      stand_in =
        anthropic!(ctx, "claude-haiku-5-5", [
          anthropic_turn("haiku_cache_write.json"),
          anthropic_turn("haiku_cache_read.json")
        ])

      request = ask(ctx, %{system: long_system(), max_tokens: 32})

      assert {:ok, %Answer{} = first} = Call.text(request)
      assert {:ok, %Answer{cache: %{read: read}} = second} = Call.text(request)

      assert first.cache.write > 0
      assert read > 0
      assert second.usage.cache_read == read

      asked = AI.assert_asked(stand_in)
      assert asked.headers["x-api-key"] == ctx.key

      assert [%{"cache_control" => %{"type" => "ephemeral"}} | _rest] =
               List.wrap(asked.body["system"])
    end

    test "a model that thinks: adaptive thinking at the job's effort and a typed answer", ctx do
      stand_in =
        anthropic!(ctx, "claude-haiku-5-5", [anthropic_turn("haiku_typed.json")], effort: :low)

      request =
        ask(ctx, %{
          schema: Verdict,
          system: "You label support messages.",
          messages: [
            %{role: "user", content: "Label: 'I want my money back.' Score 1-5 for urgency."}
          ],
          max_tokens: 200
        })

      assert {:ok,
              %Answer{object: %Verdict{label: label, score: score}, model: "claude-haiku-5-5"}} =
               Call.object(request)

      assert is_binary(label) and is_integer(score)

      %{body: body} = AI.assert_asked(stand_in)
      assert body["thinking"]["type"] == "adaptive"
      refute Map.has_key?(body["thinking"], "budget_tokens")
      assert %{"effort" => "low", "format" => %{"type" => "json_schema"}} = body["output_config"]
      refute Map.has_key?(body, "tool_choice")
    end
  end
end
