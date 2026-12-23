# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Agents.ClaudeCode do
  @moduledoc """
  Claude Code, run with nobody there (`claude -p`, its pages "Run Claude Code programmatically" and
  "CLI reference", read 2026-12-23).

  A repository is a stranger's, and its own settings can run commands. So the program is started in
  a way that takes nothing from it:

  | Argument | What it does |
  |---|---|
  | `--bare` | no hooks, skills, subagents, `CLAUDE.md` or servers found in the folder |
  | `--setting-sources user` | the project's settings files are not read; bare mode alone still takes their `env` and helper commands |
  | `CLAUDE_CONFIG_DIR` | the user's settings are the task's own, and empty again at every start |
  | `CLAUDE_CODE_SUBPROCESS_ENV_SCRUB` | the commands the agent runs do not get the model's key |
  | `--strict-mcp-config --mcp-config` | one MCP server, the site's hub; in bare mode the servers named on the command line still connect |
  | `--permission-mode dontAsk --permission-prompts none` | what is not on the list is refused, and nothing waits for an answer |
  | `--tools`, `--allowedTools` | the shell, reading and editing files, and the hub |

  `--dangerously-skip-permissions` is never used.

  The prompt goes in through the program's input and the hub's token through a file, since every
  program of the machine can read a command line. Bare mode takes no subscription login: the key is
  `ANTHROPIC_API_KEY` of this program's own environment.

  `total_cost_usd` counts the earlier runs of a resumed conversation too, and `--max-budget-usd`
  does not, so a resumed one is given what is left.
  """

  @behaviour MishkaRunner.Agent

  @tools "Bash,Read,Edit,Write"
  @hub "mishka"
  @servers "servers.json"

  @impl true
  def key, do: "claude_code"

  @impl true
  def program, do: "claude"

  @impl true
  def counts_money?, do: true

  @impl true
  def keeps, do: ["ANTHROPIC_API_KEY"]

  @impl true
  def env(task),
    do: [
      {"CLAUDE_CONFIG_DIR", task.config},
      {"CLAUDE_CODE_SUBPROCESS_ENV_SCRUB", "1"},
      {"CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC", "1"}
    ]

  @impl true
  def files(task),
    do: %{
      "settings.json" => "{}",
      @servers => JSON.encode!(%{"mcpServers" => servers(task)})
    }

  defp servers(%{token: token, hub: hub}) when is_binary(token),
    do: %{
      @hub => %{
        "type" => "http",
        "url" => hub,
        "headers" => %{"Authorization" => "Bearer " <> token}
      }
    }

  defp servers(_no_token), do: %{}

  @impl true
  def args(task) do
    ~w(-p --bare --output-format stream-json --verbose) ++
      ["--setting-sources", "user", "--strict-mcp-config"] ++
      ["--mcp-config", Path.join(task.config, @servers)] ++
      ["--permission-mode", "dontAsk", "--permission-prompts", "none"] ++
      ["--tools", @tools, "--allowedTools", "#{@tools},mcp__#{@hub}"] ++
      conversation(task) ++ budget(task)
  end

  defp conversation(%{resume?: true, session: id}), do: ["--resume", id]
  defp conversation(%{session: id}), do: ["--session-id", id]

  defp budget(%{dollars: nil}), do: []

  defp budget(%{dollars: dollars}),
    do: ["--max-budget-usd", :erlang.float_to_binary(dollars / 1, decimals: 4)]

  @impl true
  def read(%{"type" => "system", "subtype" => "init", "session_id" => id}),
    do: [{:session_started, id}]

  # What a subagent does belongs to the turn that started it.
  def read(%{"type" => "assistant", "parent_tool_use_id" => parent}) when is_binary(parent),
    do: []

  def read(%{"type" => "assistant", "message" => %{"id" => id, "content" => content}})
      when is_list(content),
      do: [{:turn_started, id} | Enum.flat_map(content, &said/1)]

  def read(%{"type" => "result"} = result), do: spent(result) ++ [ended(result)]
  def read(_other), do: []

  defp said(%{"type" => "text", "text" => text}), do: [{:output_text_final, text}]

  defp said(%{"type" => "tool_use", "name" => name, "input" => input}),
    do: [{:tool_call, tool(name, input)}]

  defp said(_thinking), do: []

  defp tool("mcp__#{@hub}__" <> name, _input), do: "Hub: #{name}"
  defp tool(name, %{"command" => command}), do: "#{name}: #{command}"
  defp tool(name, %{"file_path" => path}), do: "#{name}: #{path}"
  defp tool(name, _input), do: name

  defp spent(%{"total_cost_usd" => dollars}) when is_number(dollars), do: [{:usage, dollars}]
  defp spent(_unknown), do: []

  defp ended(%{"subtype" => "error_max_budget_usd"}),
    do: {:run_limited, "It reached the most it may cost."}

  defp ended(%{"subtype" => "success", "is_error" => false} = result),
    do: {:run_completed, to_string(result["result"])}

  defp ended(%{"errors" => [why | _more]}) when is_binary(why), do: {:run_failed, why}
  defp ended(%{"result" => why}) when is_binary(why), do: {:run_failed, why}
  defp ended(_unsaid), do: {:run_failed, "The agent ended with an error it did not name."}
end
