# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Agents.ClaudeCodeTest do
  use ExUnit.Case, async: true

  alias MishkaRunner.Agents.ClaudeCode

  @task %{
    prompt: "Fix the search",
    session: "7f0f5b1e-6c0e-4a7b-8d5e-2f8d3c1b9a10",
    resume?: false,
    model: "small",
    wire: "anthropic",
    door: "http://127.0.0.1:41414",
    hub?: true,
    work: "/tasks/one/work",
    config: "/tasks/one/config"
  }

  defp after_flag(args, flag), do: Enum.at(args, Enum.find_index(args, &(&1 == flag)) + 1)

  test "it takes nothing from the repository and asks nobody" do
    args = ClaudeCode.args(@task)
    for flag <- ["-p", "--bare", "--strict-mcp-config"], do: assert(flag in args)
    assert after_flag(args, "--setting-sources") == "user"
    assert after_flag(args, "--permission-mode") == "dontAsk"
    assert after_flag(args, "--permission-prompts") == "none"
    assert after_flag(args, "--mcp-config") == "/tasks/one/config/servers.json"
    assert {"CLAUDE_CONFIG_DIR", "/tasks/one/config"} in ClaudeCode.env(@task)
    assert ClaudeCode.files(@task)["settings.json"] == "{}"
    refute Enum.any?(args, &(&1 =~ ~r/skip-permissions|bypass/))
  end

  test "its model and the hub are at the door, and no key and no token is with it" do
    refute Enum.join(ClaudeCode.args(@task), " ") =~ @task.prompt
    assert after_flag(ClaudeCode.args(@task), "--model") == "small"

    env = Map.new(ClaudeCode.env(@task))
    assert env["ANTHROPIC_BASE_URL"] == "http://127.0.0.1:41414/model"
    assert env["ANTHROPIC_API_KEY"] == "the-door-has-it"
    assert env["ANTHROPIC_DEFAULT_HAIKU_MODEL"] == "small"
    # It would put the permissions back to the usual ones.
    refute is_map_key(env, "CLAUDE_CODE_SUBPROCESS_ENV_SCRUB")

    assert servers(@task) == %{
             "mishka" => %{"type" => "http", "url" => "http://127.0.0.1:41414/hub"}
           }

    assert servers(%{@task | hub?: false}) == %{}
  end

  defp servers(task),
    do: JSON.decode!(ClaudeCode.files(task)["servers.json"])["mcpServers"]

  test "a new conversation has the id it is given and an old one goes on" do
    assert after_flag(ClaudeCode.args(@task), "--session-id") == @task.session
    assert after_flag(ClaudeCode.args(%{@task | resume?: true}), "--resume") == @task.session
  end

  # The fields as 2.1.352 wrote them to a stand-in.
  test "its first line says what it runs with, and it is ended when that is something else" do
    init = %{
      "type" => "system",
      "subtype" => "init",
      "session_id" => "s1",
      "permissionMode" => "dontAsk",
      "mcp_servers" => [%{"name" => "mishka", "status" => "connected"}]
    }

    assert ClaudeCode.read(init) == [session_started: "s1"]
    assert ClaudeCode.read(%{init | "mcp_servers" => []}) == [session_started: "s1"]

    for other <- [
          %{"mcp_servers" => [%{"name" => "mishka", "status" => "failed"}]},
          %{"mcp_servers" => [], "mcp_server_errors" => [%{"name" => "mishka"}]}
        ],
        do:
          assert(
            [_started, run_refused: "It could not reach the hub."] =
              ClaudeCode.read(Map.merge(init, other))
          )

    assert [_started, run_refused: "It runs with other permissions" <> _rest] =
             ClaudeCode.read(%{init | "permissionMode" => "default"})
  end

  test "an answer of the model is a turn with what it says and does" do
    line = %{
      "type" => "assistant",
      "parent_tool_use_id" => nil,
      "message" => %{
        "id" => "msg_1",
        "content" => [
          %{"type" => "thinking", "thinking" => "hm"},
          %{"type" => "text", "text" => "I look."},
          %{"type" => "tool_use", "name" => "Bash", "input" => %{"command" => "ls"}},
          %{"type" => "tool_use", "name" => "Read", "input" => %{"file_path" => "a.ex"}},
          %{"type" => "tool_use", "name" => "mcp__mishka__pages", "input" => %{}}
        ]
      }
    }

    assert ClaudeCode.read(line) == [
             turn_started: "msg_1",
             output_text_final: "I look.",
             tool_call: "Bash: ls",
             tool_call: "Read: a.ex",
             tool_call: "Hub: pages"
           ]

    assert ClaudeCode.read(%{line | "parent_tool_use_id" => "toolu_1"}) == []
  end

  test "how it ended is read from the result, not from its subtype alone" do
    result = &Map.merge(%{"type" => "result", "total_cost_usd" => 0.5}, &1)

    assert ClaudeCode.read(
             result.(%{"subtype" => "success", "is_error" => false, "result" => "Done."})
           ) == [usage: 0.5, run_completed: "Done."]

    assert [_usage, run_failed: "Overloaded"] =
             ClaudeCode.read(
               result.(%{"subtype" => "success", "is_error" => true, "result" => "Overloaded"})
             )

    gone = "No conversation found with session ID: s1"

    assert [_usage, session_gone: ^gone] =
             ClaudeCode.read(
               result.(%{"subtype" => "error_during_execution", "errors" => [gone]})
             )

    assert [_usage, run_failed: "broke"] =
             ClaudeCode.read(
               result.(%{"subtype" => "error_during_execution", "errors" => ["broke"]})
             )

    assert [_usage, run_limited: _why] =
             ClaudeCode.read(result.(%{"subtype" => "error_max_turns"}))

    assert [_usage, run_failed: _unsaid] = ClaudeCode.read(result.(%{"subtype" => "new"}))

    # What it was refused, and why the model stopped, are lines of the log.
    stopped = %{
      "subtype" => "success",
      "is_error" => false,
      "stop_reason" => "refusal",
      "permission_denials" => [%{"tool_name" => "Bash"}]
    }

    assert [
             usage: 0.5,
             tool_call: "Refused: Bash",
             output_text_final: "The model stopped: refusal.",
             run_completed: ""
           ] = ClaudeCode.read(result.(stopped))
  end

  test "a line it does not know says nothing" do
    for line <- [%{}, %{"type" => "system", "subtype" => "api_retry"}, %{"type" => "new"}],
        do: assert(ClaudeCode.read(line) == [])
  end
end
