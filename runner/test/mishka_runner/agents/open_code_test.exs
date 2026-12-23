# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Agents.OpenCodeTest do
  use ExUnit.Case

  import MishkaRunner.Test.Repository, only: [env: 1]

  alias MishkaRunner.Agents.OpenCode

  @task %{
    prompt: "Fix the search",
    session: "ses_1",
    resume?: false,
    dollars: nil,
    hub: "https://site.test/mcp/dev",
    token: "token-of-one-task",
    work: "/work",
    config: "/config"
  }

  defp settings(task), do: JSON.decode!(OpenCode.files(task)["opencode.json"])

  # The effect of the last rule that fits, as OpenCode decides.
  defp effect(rules, action, resource) do
    fits? = fn pattern, value ->
      value =~
        Regex.compile!("\\A" <> String.replace(Regex.escape(pattern), "\\*", ".*") <> "\\z")
    end

    rules
    |> Enum.filter(&(fits?.(&1["action"], action) and fits?.(&1["resource"], resource)))
    |> List.last()
    |> Map.fetch!("effect")
  end

  test "it takes nothing from the repository, and what is not on the list is refused" do
    args = OpenCode.args(@task)
    assert "--standalone" in args
    refute "--auto" in args
    env = Map.new(OpenCode.env(@task))
    assert env["OPENCODE_CONFIG_DIR"] == "/config"
    assert env["OPENCODE_DISABLE_PROJECT_CONFIG"] == "1"
    assert env["OPENCODE_DISABLE_CLAUDE_CODE"] == "1"

    for {name, path} <- env, name =~ "XDG", do: assert(String.starts_with?(path, "/config/"))

    %{"permissions" => permissions, "policies" => policies} = settings(@task)

    for {tool, effect} <- [
          {"shell", "allow"},
          {"edit", "allow"},
          {"mishka_pages", "allow"},
          {"webfetch", "deny"},
          {"subagent", "deny"},
          {"evil_tool", "deny"}
        ] do
      assert {tool, effect(permissions, tool, "x")} == {tool, effect}
      assert {tool, effect(policies, "tool.use", tool <> ":x")} == {tool, effect}
    end

    assert effect(policies, "mcp.use", "mishka") == "allow"
    assert effect(policies, "mcp.use", "evil") == "deny"
    assert effect(policies, "plugin.use", "evil") == "deny"
    assert effect(policies, "skill.use", "evil") == "deny"
  end

  test "the prompt and the token are not on the command line" do
    line = Enum.join(OpenCode.args(@task), " ")
    refute line =~ @task.prompt
    refute line =~ @task.token
    assert %{"mishka" => server} = settings(@task)["mcp"]["servers"]
    assert %{"url" => "https://site.test/mcp/dev", "oauth" => false, "type" => "remote"} = server
    assert server["headers"] == %{"Authorization" => "Bearer token-of-one-task"}
    assert settings(%{@task | token: nil})["mcp"]["servers"] == %{}
  end

  test "it gets the key of its model's provider and no other" do
    env(%{"MISHKA_RUNNER_OPENCODE_MODEL" => nil})
    assert OpenCode.keeps() == ["OPENCODE_API_KEY"]
    refute Map.has_key?(settings(@task), "model")
    env(%{"MISHKA_RUNNER_OPENCODE_MODEL" => "my-provider/a/model"})
    assert OpenCode.keeps() == ["MY_PROVIDER_API_KEY"]
    assert settings(@task)["model"] == "my-provider/a/model"
  end

  test "an old conversation goes on" do
    refute "--session" in OpenCode.args(@task)
    assert ["--session", "ses_1"] = Enum.take(OpenCode.args(%{@task | resume?: true}), -2)
  end

  test "an answer is a turn with what it says, does and costs" do
    line = &%{"type" => &1, "sessionID" => "ses_1", "part" => &2}

    assert OpenCode.read(line.("step_start", %{"messageID" => "msg_1"})) ==
             [session_started: "ses_1", turn_started: "msg_1"]

    assert OpenCode.read(line.("text", %{"text" => "I look."})) == [output_text_final: "I look."]

    for {tool, input, says} <- [
          {"shell", %{"command" => "ls"}, "Shell: ls"},
          {"edit", %{"path" => "a.ex"}, "Edit: a.ex"},
          {"glob", %{"pattern" => "*"}, "Glob"},
          {"mishka_pages", %{}, "Hub: pages"}
        ] do
      part = %{"tool" => tool, "state" => %{"input" => input}}
      assert OpenCode.read(line.("tool_use", part)) == [tool_call: says]
    end

    assert OpenCode.read(line.("step_finish", %{"reason" => "tool-calls", "cost" => 0.1})) ==
             [turn_cost: 0.1]

    assert OpenCode.read(line.("step_finish", %{"reason" => "stop", "cost" => 0.1})) ==
             [turn_cost: 0.1, run_completed: ""]

    assert OpenCode.read(line.("step_finish", %{"reason" => "length", "cost" => 0})) ==
             [turn_cost: 0, run_failed: "The model stopped: length."]

    assert OpenCode.read(%{"type" => "error", "error" => %{"message" => "no"}}) == [
             run_failed: "no"
           ]

    assert OpenCode.read(%{"type" => "something_new"}) == []
  end
end
