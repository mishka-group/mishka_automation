# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Agents.OpenCode do
  @moduledoc """
  OpenCode from 2.2.6 on, run with nobody there (`opencode run`, its pages "CLI", "Config",
  "Permissions", "Policies" and "Instructions", read 2026-12-25, and what 2.2.6 asked of a stand-in).

  A repository is a stranger's, and its own settings can run commands. So the program is started in a
  way that takes nothing from it:

  | Setting | What it does |
  |---|---|
  | `OPENCODE_CONFIG_DIR` and the `XDG` folders | the user's settings, sessions and logins are the task's own |
  | `OPENCODE_DISABLE_PROJECT_CONFIG`, `OPENCODE_DISABLE_CLAUDE_CODE` | no settings, plugins, `AGENTS.md`, `CLAUDE.md` or skills of the repository |
  | `permissions`, `policies` | the shell, reading and editing files, and the hub; every other tool, plugin, skill and server is refused, and no other file can take a policy back |
  | `providers`, `provider.use` | the model is asked at the door of the box and nowhere else; its free models and the list of all models are off |
  | `share` | nothing it says is put on a page of its maker |
  | `--standalone` | a server of its own, which ends with it, and not the one of the user |
  | `--title` | it asks no model for a name of the conversation, which it would not tell the cost of |

  `--auto` is never used: it says yes to all that is not refused by name.

  The prompt goes in through the program's input, since every program of the machine can read a command line.

  It works with many makers, so the machine's owner says which: the model as `provider/model`, the address and
  the variable of the key (`MishkaRunner.Agent.Setting`). The key stays in this program.
  """

  @behaviour MishkaRunner.Agent

  @hub "mishka"
  @tools ~w(read edit glob grep shell) ++ ["#{@hub}_*"]

  @impl true
  def key, do: "opencode"

  @impl true
  def program, do: "opencode"

  @impl true
  def least_version, do: "2.2.6"

  @impl true
  def usual, do: %{wire: "openai_chat"}

  @doc "The provider in front of the first `/` is for the site's prices; its maker does not know it."
  @impl true
  def asks(model) do
    case String.split(model, "/", parts: 2) do
      [_provider, model] -> model
      [model] -> model
    end
  end

  @impl true
  def keeps_between_tries, do: ["data"]

  @impl true
  def prompt(prompt), do: prompt

  @impl true
  def env(%{config: config}) do
    [
      {"OPENCODE_CONFIG_DIR", config},
      {"XDG_CONFIG_HOME", Path.join(config, "xdg")},
      {"XDG_DATA_HOME", Path.join(config, "data")},
      {"XDG_STATE_HOME", Path.join(config, "state")},
      {"XDG_CACHE_HOME", Path.join(config, "cache")},
      {"OPENCODE_DISABLE_PROJECT_CONFIG", "1"},
      {"OPENCODE_DISABLE_CLAUDE_CODE", "1"},
      {"OPENCODE_DISABLE_FREE_MODELS", "1"},
      {"OPENCODE_DISABLE_MODELS_FETCH", "1"}
    ]
  end

  @impl true
  def files(task) do
    settings = %{
      "update" => "disable",
      "share" => "disabled",
      "model" => "#{@hub}/#{task.model}",
      "providers" => %{@hub => provider(task)},
      "permissions" => [
        rule("*", "*", "deny") | Enum.map(@tools, &rule(&1, "*", "allow")) ++ outside(task)
      ],
      "policies" =>
        Enum.map(
          ~w(tool.use plugin.use skill.use websearch.use mcp.use provider.use),
          &rule(&1, "*", "deny")
        ) ++
          Enum.map(@tools, &rule("tool.use", "#{&1}:*", "allow")) ++
          [rule("mcp.use", @hub, "allow"), rule("provider.use", @hub, "allow")],
      "mcp" => %{"servers" => servers(task)}
    }

    %{"opencode.json" => JSON.encode!(settings)}
  end

  # Long outputs of its own tools are kept outside of the work, as is what a build writes.
  defp outside(task) do
    for folder <- ["/tmp/*", Path.join(task.config, "data/*")],
        do: rule("external_directory", folder, "allow")
  end

  @packages %{
    "anthropic" => {"anthropic-compatible", "/model/v1"},
    "openai_responses" => {"openai-compatible/responses", "/model/v1"},
    "openai_chat" => {"openai-compatible", "/model"}
  }

  defp provider(task) do
    {package, path} = Map.get(@packages, task.wire, @packages["openai_chat"])

    %{
      "name" => "The door",
      "package" => "@opencode/ai/providers/#{package}",
      "settings" => %{"baseURL" => task.door <> path, "apiKey" => "the-door-has-it"},
      "models" => %{task.model => %{"modelID" => task.model, "name" => task.model}}
    }
  end

  defp rule(action, resource, effect),
    do: %{"action" => action, "resource" => resource, "effect" => effect}

  defp servers(%{hub?: false}), do: %{}

  defp servers(task) do
    %{
      @hub => %{
        "type" => "remote",
        "url" => task.door <> "/hub",
        "oauth" => false
      }
    }
  end

  @impl true
  def args(task), do: ~w(run --standalone --format json) ++ conversation(task)

  defp conversation(%{resume?: true, session: id}), do: ["--session", id]
  defp conversation(_new), do: ["--title", "Task"]

  @impl true
  def read(%{"type" => "step_start", "sessionID" => id, "part" => %{"messageID" => turn}}),
    do: [{:session_started, id}, {:turn_started, turn}]

  def read(%{"type" => "text", "part" => %{"text" => text}}), do: [{:output_text_final, text}]

  def read(%{"type" => "tool_use", "part" => %{"tool" => name} = part}) do
    said = tool(name, get_in(part, ["state", "input"]))
    refused? = get_in(part, ["state", "status"]) == "error"
    [{:tool_call, if(refused?, do: "Refused or failed: " <> said, else: said)}]
  end

  def read(%{"type" => "step_finish", "part" => part}), do: cost(part) ++ ended(part)

  def read(%{"type" => "error", "error" => %{"message" => why}}) when is_binary(why),
    do: [{:run_failed, why}]

  def read(_other), do: []

  defp tool(@hub <> "_" <> name, _input), do: "Hub: #{name}"
  defp tool("shell", %{"command" => command}), do: "Shell: #{command}"
  defp tool(name, %{"path" => path}), do: "#{String.capitalize(name)}: #{path}"
  defp tool(name, _input), do: String.capitalize(name)

  defp cost(%{"cost" => dollars}) when is_number(dollars), do: [{:turn_cost, dollars}]
  defp cost(_unknown), do: []

  # It has no line for the end, and the answer that asks for no tool is not always the last one.
  defp ended(%{"reason" => why}) when is_binary(why) and why not in ["stop", "tool-calls"],
    do: [{:output_text_final, "The model stopped: #{why}."}]

  defp ended(_going_on), do: []
end
