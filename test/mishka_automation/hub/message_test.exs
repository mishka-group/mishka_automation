# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.MessageTest do
  @moduledoc """
  The JSON-RPC message the hub takes (`MishkaAutomation.Hub.Message`): what real clients send in
  every revision it serves passes, open objects pass as they came within their bounds, and a key
  the spec does not name, a wrong type or a huge or deep open object is refused with one
  sentence that names it.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Hub.{Message, Strict}

  defp request(method, params, id \\ 1),
    do: %{"jsonrpc" => "2.0", "id" => id, "method" => method, "params" => params}

  defp initialize(params), do: request("initialize", params)

  defp deep(levels), do: Enum.reduce(1..levels, true, fn _level, inner -> %{"a" => inner} end)

  describe "real clients pass" do
    test "the initialize of Claude Code, Cursor, VS Code and OpenCode" do
      for params <- [
            %{
              "protocolVersion" => "2025-06-18",
              "capabilities" => %{"roots" => %{}, "elicitation" => %{}},
              "clientInfo" => %{"name" => "claude-code", "version" => "2.1.0"}
            },
            %{
              "protocolVersion" => "2025-06-18",
              "capabilities" => %{
                "tools" => true,
                "prompts" => false,
                "resources" => true,
                "logging" => false,
                "elicitation" => %{},
                "roots" => %{"listChanged" => false}
              },
              "clientInfo" => %{"name" => "cursor-vscode", "version" => "1.0.0"}
            },
            %{
              "protocolVersion" => "2025-11-25",
              "capabilities" => %{
                "roots" => %{"listChanged" => true},
                "sampling" => %{},
                "elicitation" => %{"form" => %{}, "url" => %{}},
                "tasks" => %{"requests" => %{"sampling" => %{"createMessage" => %{}}}},
                "experimental" => %{"vendor.feature" => %{"on" => true}}
              },
              "clientInfo" => %{
                "name" => "Visual Studio Code",
                "title" => "VS Code",
                "version" => "1.107.0",
                "websiteUrl" => "https://code.visualstudio.com",
                "icons" => [%{"src" => "https://example.com/i.png", "mimeType" => "image/png"}],
                "vendorExtra" => "kept as it came"
              },
              "_meta" => %{"com.example/trace" => "abc"}
            },
            %{
              "protocolVersion" => "2025-03-26",
              "capabilities" => %{},
              "clientInfo" => %{"name" => "opencode", "version" => "0.15.0"}
            }
          ] do
        assert Message.check(initialize(params)) == :ok
      end
    end

    test "a 2026-07-28 request carries its version, capabilities and client in _meta" do
      meta = %{
        "io.modelcontextprotocol/protocolVersion" => "2026-07-28",
        "io.modelcontextprotocol/clientCapabilities" => %{"elicitation" => %{}},
        "io.modelcontextprotocol/clientInfo" => %{"name" => "claude-code", "version" => "3.0.0"},
        "progressToken" => "p1"
      }

      assert Message.check(request("tools/list", %{"_meta" => meta})) == :ok

      assert Message.check(
               request("tools/call", %{
                 "name" => "find_tools",
                 "arguments" => %{"input" => %{"text" => "posts"}},
                 "_meta" => meta,
                 "inputResponses" => %{"e1" => %{"action" => "accept"}},
                 "requestState" => "opaque"
               })
             ) == :ok
    end

    test "tools/call with a task, ping, a cursor, notifications, a client's answer and a batch" do
      for message <- [
            request("tools/call", %{"name" => "x", "task" => %{"ttl" => 60_000}}),
            request("tools/call", %{"name" => "x"}, "id-as-text"),
            request("tools/list", %{"cursor" => "next"}),
            %{"jsonrpc" => "2.0", "id" => 3, "method" => "ping"},
            %{"jsonrpc" => "2.0", "method" => "notifications/initialized"},
            %{
              "jsonrpc" => "2.0",
              "method" => "notifications/cancelled",
              "params" => %{"requestId" => 2, "reason" => "user"}
            },
            %{"jsonrpc" => "2.0", "id" => 9, "result" => %{}},
            %{
              "jsonrpc" => "2.0",
              "id" => 9,
              "method" => "resources/list",
              "params" => %{"x" => 1}
            },
            %{"_json" => [request("ping", nil), request("tools/list", %{}, 2)]}
          ] do
        assert Message.check(message) == :ok, inspect(message)
      end
    end
  end

  describe "refused, naming what was wrong" do
    test "a key the message or a method's params does not take" do
      assert {:refused, 1, -32_600, "status is not taken here."} =
               Message.check(Map.put(request("tools/list", %{}), "status", "draft"))

      assert {:refused, 1, -32_602, "params.foo is not taken here."} =
               Message.check(request("tools/call", %{"name" => "x", "foo" => 1}))

      assert {:refused, 1, -32_602, "params.limit is not taken here."} =
               Message.check(request("tools/list", %{"limit" => 5}))

      assert {:refused, 1, -32_602, "params.extra is not taken here."} =
               Message.check(request("ping", %{"extra" => 1}))

      assert {:refused, 1, -32_602, "params.sessionId is not taken here."} =
               Message.check(
                 initialize(%{
                   "protocolVersion" => "2025-06-18",
                   "capabilities" => %{},
                   "clientInfo" => %{"name" => "a", "version" => "1"},
                   "sessionId" => "x"
                 })
               )
    end

    test "what initialize and tools/call need, and wrong types" do
      assert {:refused, 1, _code, missing} = Message.check(initialize(%{}))
      assert missing =~ "params.protocolVersion"
      assert missing =~ "params.capabilities"
      assert missing =~ "params.clientInfo"
      assert missing =~ "is missing"

      assert {:refused, 1, _code, "params.clientInfo.name is text."} =
               Message.check(
                 initialize(%{
                   "protocolVersion" => "2025-06-18",
                   "capabilities" => %{},
                   "clientInfo" => %{"name" => 5, "version" => "1"}
                 })
               )

      assert {:refused, 1, _code, "params.name is missing."} =
               Message.check(request("tools/call", %{"arguments" => %{}}))

      assert {:refused, 1, _code, "params.arguments is a JSON object."} =
               Message.check(request("tools/call", %{"name" => "x", "arguments" => "{}"}))

      assert {:refused, 1, _code, "params is a JSON object."} =
               Message.check(request("tools/call", "x"))

      assert {:refused, 1, _code, "params.cursor is text."} =
               Message.check(request("tools/list", %{"cursor" => 5}))

      assert {:refused, nil, -32_600, sentence} =
               Message.check(%{"jsonrpc" => "1.0", "id" => [1], "method" => "ping"})

      assert sentence =~ "jsonrpc"
      assert sentence =~ "id"
    end

    test "an open object too big or too deep, and an over-long text" do
      base = %{
        "protocolVersion" => "2025-06-18",
        "capabilities" => %{},
        "clientInfo" => %{"name" => "a", "version" => "1"}
      }

      assert {:refused, 1, _code, deep_sentence} =
               Message.check(initialize(%{base | "capabilities" => deep(9)}))

      assert deep_sentence == "params.capabilities is too big: at most 16 KiB and 8 levels deep."

      huge = %{"x" => String.duplicate("a", 20_000)}

      for key <- ~w(capabilities _meta) do
        assert {:refused, 1, _code, sentence} =
                 Message.check(initialize(Map.put(base, key, huge)))

        assert sentence =~ "params.#{key} is too big"
      end

      assert {:refused, 1, _code, too_deep} =
               Message.check(request("tools/call", %{"name" => "x", "arguments" => deep(33)}))

      assert too_deep =~ "params.arguments is too big: at most 1024 KiB and 32 levels deep"

      assert {:refused, 1, _code, long} =
               Message.check(request(String.duplicate("m", 129), %{}))

      assert long =~ "method"

      assert {:refused, nil, _code, _id} =
               Message.check(request("ping", nil, String.duplicate("i", 257)))
    end

    test "a message with no method, and not a client's answer, is -32600 with its id" do
      assert {:refused, 7, -32_600, "method is missing."} =
               Message.check(%{"jsonrpc" => "2.0", "id" => 7})

      assert {:refused, nil, -32_600, "method is missing."} =
               Message.check(%{"jsonrpc" => "2.0", "params" => %{}})

      assert {:refused, 2, -32_600, "method is missing."} =
               Message.check(%{
                 "_json" => [request("ping", nil), %{"jsonrpc" => "2.0", "id" => 2}]
               })

      assert Message.check(%{"jsonrpc" => "2.0", "id" => 9, "error" => %{"code" => 1}}) == :ok
    end

    test "a body that is not one object, and a batch of none or too many" do
      assert {:refused, nil, -32_600, _sentence} = Message.check(%{"_json" => "text"})
      assert {:refused, nil, -32_600, _sentence} = Message.check(%{"_json" => []})

      assert {:refused, nil, -32_600, "A batch holds 1 to 20 messages."} =
               Message.check(%{"_json" => for(id <- 1..21, do: request("ping", nil, id))})

      assert {:refused, 2, _code, "params.foo is not taken here."} =
               Message.check(%{
                 "_json" => [request("ping", nil), request("ping", %{"foo" => 1}, 2)]
               })
    end

    test "a batch only on a protocol before 2025-06-18, as Ash AI's server reads the header" do
      batch = %{"_json" => [request("ping", nil), request("tools/list", %{}, 2)]}

      assert Message.check(batch, nil) == :ok
      assert Message.check(batch, "2025-03-26") == :ok

      for version <- ~w(2025-06-18 2025-11-25 2026-07-28) do
        assert {:refused, nil, -32_600, sentence} = Message.check(batch, version)

        assert sentence ==
                 "A batch is not taken on protocol #{version}. Send one message a request."
      end

      assert {:refused, nil, -32_600, odd} =
               Message.check(batch, "9999\n" <> String.duplicate("v", 100))

      refute odd =~ "\n"
      refute odd =~ String.duplicate("v", 65)
    end
  end

  describe "a sentence is safe to answer and to log" do
    test "names are cut and lose their control letters, and at most ten are named" do
      long = String.duplicate("k", 200) <> "\n\e[31m"
      keys = for n <- 1..30, into: %{long => 1}, do: {"key#{n}", n}

      assert {:refused, 1, _code, sentence} =
               Message.check(Map.merge(request("ping", nil), keys))

      refute sentence =~ "\n"
      refute sentence =~ "\e"
      refute sentence =~ String.duplicate("k", 65)
      assert sentence |> String.split(", ") |> length() == 10
    end

    test "the bounds read the size before the depth" do
      assert Strict.within?(deep(8), :open_object)
      refute Strict.within?(deep(9), :open_object)
      assert Strict.within?(deep(32), :tool_input)
      refute Strict.within?(deep(33), :tool_input)
      refute Strict.within?(%{"x" => String.duplicate("a", 17 * 1024)}, :open_object)
    end
  end
end
