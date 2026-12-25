# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Agents.OpenCodeTest do
  use ExUnit.Case, async: true

  alias MishkaRunner.Agents.OpenCode

  @task %{
    prompt: "Fix the search",
    session: "ses_1",
    resume?: false,
    model: "some/model",
    wire: "openai_chat",
    door: "http://127.0.0.1:41414",
    hub?: true,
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

  test "its model and the hub are at the door, and no key and no token is with it" do
    refute Enum.join(OpenCode.args(@task), " ") =~ @task.prompt

    # 2.2.6 asks a stand-in at these addresses, for each way of asking.
    for {wire, package, address} <- [
          {"openai_chat", "openai-compatible", "/model"},
          {"openai_responses", "openai-compatible/responses", "/model/v1"},
          {"anthropic", "anthropic-compatible", "/model/v1"}
        ] do
      settings = settings(%{@task | wire: wire})
      assert settings["model"] == "mishka/some/model"
      assert %{"mishka" => provider} = settings["providers"]
      assert provider["package"] == "@opencode/ai/providers/" <> package

      assert provider["settings"] == %{
               "baseURL" => "http://127.0.0.1:41414" <> address,
               "apiKey" => "the-door-has-it"
             }

      assert %{"some/model" => %{"modelID" => "some/model"}} = provider["models"]
    end

    %{"policies" => policies, "share" => "disabled"} = settings(@task)
    assert effect(policies, "provider.use", "mishka") == "allow"
    assert effect(policies, "provider.use", "opencode") == "deny"
    env = Map.new(OpenCode.env(@task))
    assert env["OPENCODE_DISABLE_FREE_MODELS"] == "1"

    assert settings(@task)["mcp"]["servers"] == %{
             "mishka" => %{
               "type" => "remote",
               "url" => "http://127.0.0.1:41414/hub",
               "oauth" => false
             }
           }

    assert settings(%{@task | hub?: false})["mcp"]["servers"] == %{}
  end

  test "it writes outside of the work only where its tools and a build keep things" do
    %{"permissions" => permissions} = settings(@task)

    for {path, effect} <- [
          {"/tmp/build/a", "allow"},
          {"/config/data/out", "allow"},
          {"/config/opencode.json", "deny"},
          {"/etc/passwd", "deny"}
        ],
        do: assert({path, effect(permissions, "external_directory", path)} == {path, effect})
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
             [turn_cost: 0.1]

    assert OpenCode.read(line.("step_finish", %{"reason" => "length", "cost" => 0})) ==
             [turn_cost: 0, output_text_final: "The model stopped: length."]

    refused = %{
      "tool" => "shell",
      "state" => %{"status" => "error", "input" => %{"command" => "ls"}}
    }

    assert OpenCode.read(line.("tool_use", refused)) == [
             tool_call: "Refused or failed: Shell: ls"
           ]

    assert OpenCode.read(%{"type" => "error", "error" => %{"message" => "no"}}) == [
             run_failed: "no"
           ]

    assert OpenCode.read(%{"type" => "something_new"}) == []
  end
end
