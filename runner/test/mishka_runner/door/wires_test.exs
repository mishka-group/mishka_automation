# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Door.WiresTest do
  use ExUnit.Case, async: true

  alias MishkaRunner.Door.{Sums, Wire}
  alias MishkaRunner.Door.Wires.{Anthropic, Chat, Responses}

  # The tokens known after `events`, and whether the last of them was the end.
  defp used(wire, events) do
    Enum.reduce(events, {%{}, false}, fn event, {known, _over?} -> wire.used(event, known) end)
  end

  test "the wires that ship are found by their keys" do
    assert %{"anthropic" => Anthropic, "openai_responses" => Responses, "openai_chat" => Chat} =
             Wire.all()
  end

  describe "Anthropic" do
    test "a stream tells what was read first and what was written last" do
      start = %{
        "type" => "message_start",
        "message" => %{
          "usage" => %{
            "input_tokens" => 12,
            "cache_read_input_tokens" => 900,
            "cache_creation_input_tokens" => 40,
            "output_tokens" => 1
          }
        }
      }

      delta = %{"type" => "message_delta", "usage" => %{"output_tokens" => 77}}
      text = %{"type" => "content_block_delta", "delta" => %{"text" => "usage"}}

      assert used(Anthropic, [start, text]) ==
               {%{in: 12, cache_read: 900, cache_write: 40}, false}

      assert used(Anthropic, [start, text, delta, %{"type" => "message_stop"}]) ==
               {%{in: 12, cache_read: 900, cache_write: 40, out: 77}, true}
    end

    test "what is written for an hour is told beside all that was written" do
      usage = %{
        "output_tokens" => 5,
        "cache_creation_input_tokens" => 40,
        "cache_creation" => %{
          "ephemeral_5m_input_tokens" => 10,
          "ephemeral_1h_input_tokens" => 30
        }
      }

      assert used(Anthropic, [%{"type" => "message", "usage" => usage}]) ==
               {%{out: 5, cache_write: 40, cache_write_hour: 30}, true}
    end

    test "an answer of several rounds counts all of them" do
      round = %{"input_tokens" => 10, "output_tokens" => 5}

      answer = %{
        "type" => "message",
        "usage" => Map.put(round, "iterations", [round, %{round | "input_tokens" => 100}])
      }

      assert used(Anthropic, [answer]) == {%{in: 110, out: 10}, true}
    end

    test "what makes it dearer is taken out, and the most it may write is known" do
      asked = %{
        "model" => "small",
        "max_tokens" => 500,
        "service_tier" => "auto",
        "speed" => "fast"
      }

      assert Anthropic.ask(asked) == {:ok, %{"model" => "small", "max_tokens" => 500}, 500}
      assert {:ok, _asked, 128_000} = Anthropic.ask(%{"model" => "small"})
    end

    test "nothing makes its maker fetch or run something" do
      own = [%{"name" => "read"}, %{"type" => "custom"}, %{"type" => "bash_20250124"}]
      assert {:ok, _asked, _most} = Anthropic.ask(%{"tools" => own})

      picture = %{"type" => "image", "source" => %{"type" => "url", "url" => "https://a.test/b"}}
      result = %{"type" => "tool_result", "content" => [picture]}

      for body <- [
            %{"tools" => own ++ [%{"type" => "web_search_20250305"}]},
            %{"tools" => [%{"type" => "code_execution_20250825"}]},
            %{"tools" => ["web_search"]},
            %{"tools" => [%{"type" => 5}]},
            %{"mcp_servers" => [%{"url" => "https://a.test"}]},
            %{"messages" => [%{"role" => "user", "content" => [picture]}]},
            %{"messages" => [%{"role" => "user", "content" => [result]}]}
          ],
          do: assert({:refuse, _why} = Anthropic.ask(body))

      # What a tool was called with is only data.
      call = %{"type" => "tool_use", "input" => %{"source" => %{"type" => "url"}}}

      assert {:ok, _, _} =
               Anthropic.ask(%{"messages" => [%{"role" => "assistant", "content" => [call]}]})
    end
  end

  describe "Responses" do
    test "the end of a stream tells it all, and what was cached is no part of what was read anew" do
      usage = %{
        "input_tokens" => 1_000,
        "input_tokens_details" => %{"cached_tokens" => 900},
        "output_tokens" => 30
      }

      known = %{in: 100, cache_read: 900, out: 30}

      for ended <- ~w(completed incomplete failed) do
        event = %{"type" => "response." <> ended, "response" => %{"usage" => usage}}

        assert used(Responses, [
                 %{"type" => "response.created", "response" => %{"usage" => nil}},
                 event
               ]) == {known, true}
      end

      assert used(Responses, [%{"object" => "response", "usage" => usage}]) == {known, true}
    end

    test "nothing makes its maker fetch or run something" do
      own = [
        %{"type" => "function"},
        %{"type" => "namespace", "tools" => [%{"type" => "function"}]}
      ]

      asked = %{
        "tools" => own,
        "max_output_tokens" => 9,
        "service_tier" => "priority",
        "background" => true
      }

      assert Responses.ask(asked) == {:ok, %{"tools" => own, "max_output_tokens" => 9}, 9}

      said = &%{"input" => [%{"role" => "user", "content" => [&1]}]}
      assert {:ok, _, _} = Responses.ask(said.(%{"image_url" => "data:image/png;base64,AA"}))

      for body <- [
            %{"tools" => [%{"type" => "web_search"}]},
            %{"tools" => [%{}]},
            %{"tools" => [%{"type" => "namespace", "tools" => [%{"type" => "mcp"}]}]},
            %{"input" => [%{"type" => "more", "tools" => [%{"type" => "web_search"}]}]},
            %{
              "input" => [
                %{
                  "type" => "function_call_output",
                  "output" => [%{"file_url" => "https://a.test"}]
                }
              ]
            },
            said.(%{"image_url" => "https://a.test/b.png"})
          ],
          do: assert({:refuse, _why} = Responses.ask(body))
    end
  end

  describe "Chat" do
    test "a stream is asked for its counts, which only its end makes final" do
      asked = %{"model" => "small", "stream" => true, "n" => 4, "max_tokens" => 7}

      assert Chat.ask(asked) ==
               {:ok,
                %{
                  "model" => "small",
                  "stream" => true,
                  "max_tokens" => 7,
                  "stream_options" => %{"include_usage" => true}
                }, 7}

      usage = %{
        "prompt_tokens" => 50,
        "completion_tokens" => 9,
        "prompt_tokens_details" => %{"cached_tokens" => 20}
      }

      known = %{in: 30, cache_read: 20, out: 9}
      chunk = %{"object" => "chat.completion.chunk", "usage" => usage}
      assert used(Chat, [%{"choices" => [], "usage" => nil}, chunk]) == {known, false}
      assert used(Chat, [%{"object" => "chat.completion", "usage" => usage}]) == {known, true}

      # DeepSeek names what was cached in its own way.
      own = %{"prompt_tokens" => 50, "completion_tokens" => 9, "prompt_cache_hit_tokens" => 20}
      assert used(Chat, [%{"usage" => own}]) == {known, false}
    end

    # The last lines of two real streams of a gateway that says what each cost by its list, 2026-12-26.
    test "what a real stream used costs what its gateway says" do
      price = %{model: "deepseek", in: 0.15, out: 0.6, cache_read: 0.003, cache_write: nil}

      for {cached, written, list_cost} <- [{0, 102, 0.00029325}, {1_280, 120, 0.00011589}] do
        usage = %{
          "prompt_tokens" => 1_547,
          "completion_tokens" => written,
          "total_tokens" => 1_547 + written,
          "prompt_tokens_details" => %{"cached_tokens" => cached},
          "cost" => 0,
          "opencode" => %{"list_cost" => list_cost}
        }

        last = %{"object" => "chat.completion.chunk", "choices" => [], "usage" => usage}
        assert {known, false} = used(Chat, [last])
        assert known == %{in: 1_547 - cached, cache_read: cached, out: written}

        most = Sums.most(9_000, 120)
        used = Map.merge(%{cache_read: 0, cache_write: 0}, known)

        sums =
          [price] |> Sums.new() |> Sums.open(:one, "deepseek", most) |> Sums.close(:one, used)

        assert_in_delta Sums.spent(sums), list_cost, 0.000001
      end
    end

    test "only the words that are known go on" do
      known = %{
        "model" => "small",
        "messages" => [],
        "temperature" => 0,
        "reasoning_effort" => "low",
        "tool_choice" => "auto",
        "max_completion_tokens" => 7
      }

      others =
        Map.new(
          ~w(plugins provider route models service_tier search web_search_options any_word)a,
          &{to_string(&1), true}
        )

      assert Chat.ask(Map.merge(known, others)) == {:ok, known, 7}
    end

    test "nothing makes its maker fetch or run something" do
      picture = &%{"messages" => [%{"content" => [%{"image_url" => %{"url" => &1}}]}]}
      assert {:ok, _, _} = Chat.ask(picture.("data:image/png;base64,AA"))

      for body <- [
            picture.("https://a.test/b.png"),
            %{"tools" => [%{"type" => "browser_search"}]}
          ],
          do: assert({:refuse, _why} = Chat.ask(body))
    end
  end
end
