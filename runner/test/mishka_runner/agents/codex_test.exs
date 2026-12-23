# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Agents.CodexTest do
  use ExUnit.Case, async: true

  alias MishkaRunner.Agents.Codex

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

  test "it takes nothing from the repository and asks nobody" do
    args = Codex.args(@task)
    for flag <- ["--json", "--strict-config", "--ignore-rules"], do: assert(flag in args)
    refute Enum.any?(args, &(&1 =~ ~r/bypass|trust|full-auto/))
    assert Codex.env(@task) == [{"CODEX_HOME", "/config"}]

    settings = Codex.files(@task)["config.toml"]
    assert settings =~ ~s([projects."/work"]\ntrust_level = "untrusted"\n)

    for line <- [
          ~s(approval_policy = "never"),
          "project_doc_max_bytes = 0",
          "[features]\nhooks = false",
          ~s([shell_environment_policy]\ninherit = "core")
        ],
        do: assert(settings =~ line)
  end

  test "the prompt and the token are not on the command line" do
    assert List.last(Codex.args(@task)) == "-"
    line = Enum.join(Codex.args(@task), " ")
    refute line =~ @task.prompt
    refute line =~ @task.token

    hub =
      ~s(url = "https://site.test/mcp/dev"\nhttp_headers = { Authorization = "Bearer token-of-one-task" })

    assert Codex.files(@task)["config.toml"] =~ hub
    refute Codex.files(%{@task | token: nil})["config.toml"] =~ "mcp_servers"
  end

  test "an old conversation goes on, with the flags before it" do
    refute "resume" in Codex.args(@task)
    assert ["resume", "ses_1", "-"] = Enum.take(Codex.args(%{@task | resume?: true}), -3)
  end

  test "each thing it says or does is a turn, once" do
    item = &%{"type" => &1, "item" => Map.put(&2, "id", "item_1")}
    command = %{"type" => "command_execution", "command" => "ls"}

    assert Codex.read(item.("item.started", command)) == [
             turn_started: "item_1",
             tool_call: "Shell: ls"
           ]

    assert Codex.read(item.("item.completed", command)) == []

    assert Codex.read(item.("item.completed", %{"type" => "agent_message", "text" => "I look."})) ==
             [turn_started: "item_1", output_text_final: "I look."]

    files = %{"type" => "file_change", "changes" => [%{"path" => "a.ex"}, %{"path" => "b.ex"}]}

    assert Codex.read(item.("item.completed", files)) ==
             [turn_started: "item_1", tool_call: "Edit: a.ex, b.ex"]

    hub = %{"type" => "mcp_tool_call", "server" => "mishka", "tool" => "pages"}

    assert Codex.read(item.("item.started", hub)) == [
             turn_started: "item_1",
             tool_call: "Hub: pages"
           ]

    assert Codex.read(item.("item.completed", %{"type" => "reasoning", "text" => "hm"})) == []
  end

  test "how it ended" do
    assert Codex.read(%{"type" => "turn.completed", "usage" => %{}}) == [run_completed: ""]
    failed = %{"type" => "turn.failed", "error" => %{"message" => "no"}}
    assert Codex.read(failed) == [run_failed: "no"]
    assert Codex.read(%{"type" => "error", "message" => "no"}) == [run_failed: "no"]
    assert Codex.read(%{"type" => "something.new"}) == []
  end
end
