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
    dollars: 2.5,
    hub: "https://site.test/mcp/dev",
    token: "token-of-one-task",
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

  test "the prompt and the token are not on the command line" do
    line = Enum.join(ClaudeCode.args(@task), " ")
    refute line =~ @task.prompt
    refute line =~ @task.token

    assert %{"mcpServers" => %{"mishka" => server}} =
             JSON.decode!(ClaudeCode.files(@task)["servers.json"])

    assert server == %{
             "type" => "http",
             "url" => @task.hub,
             "headers" => %{"Authorization" => "Bearer token-of-one-task"}
           }
  end

  test "a new conversation has the id it is given and an old one goes on" do
    assert after_flag(ClaudeCode.args(@task), "--session-id") == @task.session
    assert after_flag(ClaudeCode.args(%{@task | resume?: true}), "--resume") == @task.session
  end

  test "the dollars are written as a number, and left out without a limit" do
    assert after_flag(ClaudeCode.args(%{@task | dollars: 0.1 + 0.2}), "--max-budget-usd") ==
             "0.3000"

    assert after_flag(ClaudeCode.args(%{@task | dollars: 3}), "--max-budget-usd") == "3.0000"
    refute "--max-budget-usd" in ClaudeCode.args(%{@task | dollars: nil})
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

    assert [_usage, run_limited: _why] =
             ClaudeCode.read(result.(%{"subtype" => "error_max_budget_usd", "is_error" => true}))

    assert [_usage, run_failed: "broke"] =
             ClaudeCode.read(
               result.(%{"subtype" => "error_during_execution", "errors" => ["broke"]})
             )

    assert [_usage, run_failed: _unsaid] =
             ClaudeCode.read(result.(%{"subtype" => "error_max_turns"}))
  end

  test "a line it does not know says nothing" do
    for line <- [%{}, %{"type" => "system", "subtype" => "api_retry"}, %{"type" => "new"}],
        do: assert(ClaudeCode.read(line) == [])
  end
end
