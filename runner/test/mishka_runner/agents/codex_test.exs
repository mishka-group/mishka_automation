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
    model: "small",
    wire: "openai_responses",
    door: "http://127.0.0.1:41414",
    hub?: true,
    work: "/work",
    config: "/config"
  }

  test "it takes nothing from the repository and asks nobody" do
    args = Codex.args(@task)

    for flag <- ["--json", "--strict-config", "--ignore-rules", "--skip-git-repo-check"],
        do: assert(flag in args)

    refute Enum.any?(args, &(&1 =~ ~r/bypass|trust|full-auto/))
    assert Codex.env(@task) == [{"CODEX_HOME", "/config"}]

    settings = Codex.files(@task)["config.toml"]
    assert settings =~ ~s([projects."/work"]\ntrust_level = "untrusted"\n)

    for line <- [
          ~s(approval_policy = "never"),
          "project_doc_max_bytes = 0",
          "[features]\nhooks = false\napps = false\nremote_plugin = false",
          ~s([shell_environment_policy]\ninherit = "core")
        ],
        do: assert(settings =~ line)
  end

  test "its model and the hub are at the door, and no key and no token is with it" do
    assert List.last(Codex.args(@task)) == "-"
    refute Enum.join(Codex.args(@task), " ") =~ @task.prompt

    settings = Codex.files(@task)["config.toml"]

    for part <- [
          ~s(model = "small"\nmodel_provider = "mishka"),
          ~s(base_url = "http://127.0.0.1:41414/model/v1"\nwire_api = "responses"\nsupports_websockets = false),
          ~s(remote_compaction = "unsupported"),
          ~s([mcp_servers.mishka]\nurl = "http://127.0.0.1:41414/hub"\nrequired = true)
        ],
        do: assert(settings =~ part)

    refute settings =~ ~r/key|bearer/i
    refute Codex.files(%{@task | hub?: false})["config.toml"] =~ "mcp_servers"
  end

  test "a word after a dollar sign in the task loads no skill of the repository" do
    assert Codex.prompt("Pay $5 with $deploy") =~ ~r/dollar sign.\n\nPay \$ 5 with \$ deploy$/
    assert Codex.prompt("It costs 5 $.") == "It costs 5 $."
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

    assert [_turn, tool_call: "Edit that failed: a.ex, b.ex"] =
             Codex.read(item.("item.completed", Map.put(files, "status", "failed")))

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
    # It tries many of these again.
    assert Codex.read(%{"type" => "error", "message" => "no"}) == [output_text_final: "no"]
    assert Codex.read(%{"type" => "something.new"}) == []
  end
end
