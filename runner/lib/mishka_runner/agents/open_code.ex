# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Agents.OpenCode do
  @moduledoc """
  OpenCode from 2.2.6 on, run with nobody there (`opencode run`, its pages "CLI", "Config",
  "Permissions", "Policies" and "Instructions", read 2026-12-23).

  A repository is a stranger's, and its own settings can run commands. So the program is started in a
  way that takes nothing from it:

  | Setting | What it does |
  |---|---|
  | `OPENCODE_CONFIG_DIR` and the `XDG` folders | the user's settings, sessions and logins are the task's own |
  | `OPENCODE_DISABLE_PROJECT_CONFIG`, `OPENCODE_DISABLE_CLAUDE_CODE` | no settings, plugins, `AGENTS.md`, `CLAUDE.md` or skills of the repository |
  | `permissions`, `policies` | the shell, reading and editing files, and the hub; every other tool, plugin, skill and server is refused, and no other file can take a policy back |
  | `--standalone` | a server of its own, which ends with it, and not the one of the user |
  | `--title` | it asks no model for a name of the conversation, which it would not tell the cost of |

  `--auto` is never used: it says yes to all that is not refused by name.

  The prompt goes in through the program's input and the hub's token through a file, since every program of
  the machine can read a command line. `MISHKA_RUNNER_OPENCODE_MODEL` names the model (`provider/model`),
  and the key it gets is the one of that provider, such as `ANTHROPIC_API_KEY`.

  It has no limit in dollars of its own. It tells what each answer cost, and `MishkaRunner.Session` ends it.
  """

  @behaviour MishkaRunner.Agent

  @hub "mishka"
  @tools ~w(read edit glob grep shell) ++ ["#{@hub}_*"]

  @impl true
  def key, do: "opencode"

  @impl true
  def program, do: "opencode"

  @impl true
  def counts_money?, do: true

  @impl true
  def keeps, do: [key_of(model())]

  defp model, do: System.get_env("MISHKA_RUNNER_OPENCODE_MODEL")

  defp key_of(nil), do: "OPENCODE_API_KEY"

  defp key_of(model) do
    [provider | _model] = String.split(model, "/")
    "#{provider |> String.upcase() |> String.replace(~r/[^A-Z0-9]/, "_")}_API_KEY"
  end

  @impl true
  def env(%{config: config}) do
    [
      {"OPENCODE_CONFIG_DIR", config},
      {"XDG_CONFIG_HOME", Path.join(config, "xdg")},
      {"XDG_DATA_HOME", Path.join(config, "data")},
      {"XDG_STATE_HOME", Path.join(config, "state")},
      {"XDG_CACHE_HOME", Path.join(config, "cache")},
      {"OPENCODE_DISABLE_PROJECT_CONFIG", "1"},
      {"OPENCODE_DISABLE_CLAUDE_CODE", "1"}
    ]
  end

  @impl true
  def files(task) do
    settings = %{
      "update" => "disable",
      "permissions" => [
        rule("*", "*", "deny") | Enum.map(@tools, &rule(&1, "*", "allow"))
      ],
      "policies" =>
        Enum.map(~w(tool.use plugin.use skill.use websearch.use mcp.use), &rule(&1, "*", "deny")) ++
          Enum.map(@tools, &rule("tool.use", "#{&1}:*", "allow")) ++
          [rule("mcp.use", @hub, "allow")],
      "mcp" => %{"servers" => servers(task)}
    }

    settings = if model(), do: Map.put(settings, "model", model()), else: settings
    %{"opencode.json" => JSON.encode!(settings)}
  end

  defp rule(action, resource, effect),
    do: %{"action" => action, "resource" => resource, "effect" => effect}

  defp servers(%{token: nil}), do: %{}

  defp servers(task) do
    %{
      @hub => %{
        "type" => "remote",
        "url" => task.hub,
        "oauth" => false,
        "headers" => %{"Authorization" => "Bearer " <> task.token}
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

  def read(%{"type" => "tool_use", "part" => %{"tool" => name} = part}),
    do: [{:tool_call, tool(name, get_in(part, ["state", "input"]))}]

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

  # It has no line for the end. The answer that asks for no tool is the last one.
  defp ended(%{"reason" => "stop"}), do: [{:run_completed, ""}]
  defp ended(%{"reason" => "tool-calls"}), do: []

  defp ended(%{"reason" => why}) when is_binary(why),
    do: [{:run_failed, "The model stopped: #{why}."}]

  defp ended(_unsaid), do: []
end
