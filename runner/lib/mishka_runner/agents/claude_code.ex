# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Agents.ClaudeCode do
  @moduledoc """
  Claude Code, run with nobody there (`claude -p`, its pages "Run Claude Code programmatically" and
  "CLI reference", read 2026-12-25, and what 2.1.352 said to a stand-in).

  A repository is a stranger's, and its own settings can run commands. So the program is started in
  a way that takes nothing from it:

  | Argument | What it does |
  |---|---|
  | `--bare` | no hooks, skills, subagents, `CLAUDE.md` or servers found in the folder |
  | `--setting-sources user` | the project's settings files are not read; bare mode alone still takes their `env` and helper commands |
  | `CLAUDE_CONFIG_DIR` | the user's settings are the task's own, and empty again at every start |
  | `--strict-mcp-config --mcp-config` | one MCP server, the site's hub; in bare mode the servers named on the command line still connect |
  | `--permission-mode dontAsk --permission-prompts none` | what is not on the list is refused, and nothing waits for an answer |
  | `--tools`, `--allowedTools` | the shell, reading and editing files, and the hub |
  | `--disable-slash-commands` | no skills and commands |
  | `ANTHROPIC_BASE_URL` | the model is asked at the door of the box, with a key that says nothing |

  `--dangerously-skip-permissions` is never used.

  The prompt goes in through the program's input, since every program of the machine can read a command line.
  Bare mode takes no subscription login: the key is one of the API, `ANTHROPIC_API_KEY` of this program's own
  environment, and stays there.

  Its first line says what it really runs with. A hub it did not reach or other permissions than these end the
  try, since it would go on without them. `CLAUDE_CODE_SUBPROCESS_ENV_SCRUB` is not set: it puts the
  permissions back to the usual ones.
  """

  @behaviour MishkaRunner.Agent

  # Bare mode has these three, and `Write` is none of them.
  @tools "Bash,Read,Edit"
  @permissions "dontAsk"
  @hub "mishka"
  @servers "servers.json"

  @impl true
  def key, do: "claude_code"

  @impl true
  def program, do: "claude"

  @impl true
  def least_version, do: "2.1.352"

  @impl true
  def usual,
    do: %{address: "https://api.anthropic.com", wire: "anthropic", key: "ANTHROPIC_API_KEY"}

  @impl true
  def asks(model), do: model

  @impl true
  def keeps_between_tries, do: ["projects"]

  @doc "A text that begins with a slash is a command to it, also where it has none, and then it ends."
  @impl true
  def prompt(prompt) do
    if prompt |> String.trim_leading() |> String.starts_with?("/"),
      do: "The task:\n" <> prompt,
      else: prompt
  end

  @impl true
  def env(task),
    do: [
      {"CLAUDE_CONFIG_DIR", task.config},
      {"ANTHROPIC_BASE_URL", task.door <> "/model"},
      {"ANTHROPIC_API_KEY", "the-door-has-it"},
      # Its small helper questions ask the task's model too.
      {"ANTHROPIC_DEFAULT_HAIKU_MODEL", task.model},
      {"CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC", "1"},
      {"CLAUDE_CODE_STARTUP_FAILURE_RESULTS", "1"}
    ]

  @impl true
  def files(task),
    do: %{
      "settings.json" => "{}",
      @servers => JSON.encode!(%{"mcpServers" => servers(task)})
    }

  defp servers(%{hub?: true, door: door}),
    do: %{@hub => %{"type" => "http", "url" => door <> "/hub"}}

  defp servers(_none), do: %{}

  @impl true
  def args(task) do
    ~w(-p --bare --output-format stream-json --verbose --disable-slash-commands) ++
      ["--model", task.model, "--setting-sources", "user", "--strict-mcp-config"] ++
      ["--mcp-config", Path.join(task.config, @servers)] ++
      ["--permission-mode", @permissions, "--permission-prompts", "none"] ++
      ["--tools", @tools, "--allowedTools", "#{@tools},mcp__#{@hub}"] ++
      conversation(task)
  end

  defp conversation(%{resume?: true, session: id}), do: ["--resume", id]
  defp conversation(%{session: id}), do: ["--session-id", id]

  @impl true
  def read(%{"type" => "system", "subtype" => "init", "session_id" => id} = said),
    do: [{:session_started, id} | unlike(said)]

  # What a subagent does belongs to the turn that started it.
  def read(%{"type" => "assistant", "parent_tool_use_id" => parent}) when is_binary(parent),
    do: []

  def read(%{"type" => "assistant", "message" => %{"id" => id, "content" => content}})
      when is_list(content),
      do: [{:turn_started, id} | Enum.flat_map(content, &said/1)]

  def read(%{"type" => "result"} = result),
    do: spent(result) ++ refused(result) ++ stopped(result) ++ [ended(result)]

  def read(_other), do: []

  # What it says of itself and is not what it was started with.
  defp unlike(%{"permissionMode" => other}) when other != @permissions,
    do: [{:run_refused, "It runs with other permissions than it was given: #{other}."}]

  defp unlike(%{"mcp_servers" => servers} = said) when is_list(servers) do
    lost? = Enum.any?(servers, &(&1["status"] not in ["connected", "pending"]))

    if lost? or said["mcp_server_errors"] not in [nil, []],
      do: [{:run_refused, "It could not reach the hub."}],
      else: []
  end

  defp unlike(_said), do: []

  defp refused(%{"permission_denials" => refused}) when is_list(refused),
    do: for(%{"tool_name" => name} <- refused, do: {:tool_call, "Refused: #{name}"})

  defp refused(_none), do: []

  defp stopped(%{"stop_reason" => why}) when why in ["refusal", "max_tokens"],
    do: [{:output_text_final, "The model stopped: #{why}."}]

  defp stopped(_well), do: []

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

  defp ended(%{"subtype" => "error_max_turns"}),
    do: {:run_limited, "It took as many turns as it may."}

  defp ended(%{"errors" => ["No conversation found" <> _id = why | _more]}),
    do: {:session_gone, why}

  defp ended(%{"subtype" => "success", "is_error" => false} = result),
    do: {:run_completed, to_string(result["result"])}

  defp ended(%{"errors" => [why | _more]}) when is_binary(why), do: {:run_failed, why}
  defp ended(%{"result" => why}) when is_binary(why), do: {:run_failed, why}
  defp ended(_unsaid), do: {:run_failed, "The agent ended with an error it did not name."}
end
