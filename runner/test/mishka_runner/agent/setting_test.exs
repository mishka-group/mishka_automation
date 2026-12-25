# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Agent.SettingTest do
  use ExUnit.Case

  import MishkaRunner.Test.Repository, only: [env: 1]

  alias MishkaRunner.Agent.Setting
  alias MishkaRunner.Agents.{ClaudeCode, Codex, OpenCode}
  alias MishkaRunner.Door.Wires.{Anthropic, Chat, Responses}

  setup do
    names =
      for agent <- ~w(CLAUDE_CODE CODEX OPENCODE),
          name <- ~w(MODEL ADDRESS WIRE KEY),
          do: "MISHKA_RUNNER_#{agent}_#{name}"

    env(Map.new(names ++ ~w(ANTHROPIC_API_KEY CODEX_API_KEY), &{&1, nil}))
  end

  test "an agent of one maker needs its model and its key alone" do
    env(%{"MISHKA_RUNNER_CLAUDE_CODE_MODEL" => "small", "ANTHROPIC_API_KEY" => "the-key"})
    setting = Setting.read(ClaudeCode)
    assert %{model: "small", wire: Anthropic, key: "ANTHROPIC_API_KEY"} = setting
    assert Setting.missing(setting, setting.model) == nil

    door = Setting.door(setting, ["small", "other"])
    assert door.address == "https://api.anthropic.com"
    assert door.models == %{"small" => "small", "other" => "other"}
    assert {door.key.(), door.near?} == {"the-key", false}

    assert %{wire: Responses, address: "https://api.openai.com"} = Setting.read(Codex)
  end

  test "what is missing is said" do
    setting = Setting.read(OpenCode)
    assert Setting.missing(setting, nil) =~ "names a model"
    assert Setting.missing(setting, "a/model") =~ "where the model"
    env(%{"MISHKA_RUNNER_OPENCODE_ADDRESS" => "https://api.maker.test/v1"})
    assert OpenCode |> Setting.read() |> Setting.missing("a/model") =~ "has no key"
    env(%{"MISHKA_RUNNER_OPENCODE_WIRE" => "smoke_signs"})
    assert OpenCode |> Setting.read() |> Setting.missing("a/model") =~ "how the model"
    env(%{"MISHKA_RUNNER_CODEX_KEY" => "EMPTY", "EMPTY" => ""})
    refute Codex |> Setting.read() |> Setting.key?()
  end

  test "a maker does not know the provider in front of its model, and the address is taken as it is written" do
    env(%{
      "MISHKA_RUNNER_OPENCODE_ADDRESS" => "http://127.0.0.1:11434/v1/",
      "MISHKA_RUNNER_OPENCODE_KEY" => "MAKER_KEY",
      "MAKER_KEY" => "x"
    })

    setting = Setting.read(OpenCode)
    assert setting.wire == Chat
    door = Setting.door(setting, ["maker/some/model"])
    assert door.address == "http://127.0.0.1:11434/v1"
    assert door.models == %{"some/model" => "maker/some/model"}
    assert door.near?

    # Where the paths of a wire begin with the version, the address may too.
    env(%{"MISHKA_RUNNER_OPENCODE_WIRE" => "anthropic"})
    assert Setting.door(Setting.read(OpenCode), []).address == "http://127.0.0.1:11434"
  end
end
