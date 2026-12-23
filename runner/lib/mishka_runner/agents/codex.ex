# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Agents.Codex do
  @moduledoc """
  Codex, run with nobody there (`codex exec`, its pages "Non-interactive mode", "Command line options",
  "Configuration reference" and "Agent approvals & security", read 2026-12-23).

  A repository is a stranger's, and its own settings can run commands. So the program is started in a
  way that takes nothing from it:

  | Setting | What it does |
  |---|---|
  | `CODEX_HOME` | the user's settings, sessions and login are the task's own |
  | `projects."<the copy>".trust_level = "untrusted"` | the repository's `.codex` folder is not read: no settings, hooks, rules or MCP servers of its own |
  | `--ignore-rules`, `features.hooks = false` | no rules and no hooks from anywhere else |
  | `project_doc_max_bytes = 0`, `skills` | no `AGENTS.md` and no skills |
  | `--strict-config` | a setting this version of Codex does not know ends it, instead of being left out in silence |
  | `shell_environment_policy.inherit = "core"` | the commands the agent runs do not get the model's key |
  | `approval_policy = "never"` | nothing waits for an answer |
  | `mcp_servers` | one, the site's hub |

  `--sandbox danger-full-access` turns off Codex's own sandbox, as its page asks inside a container: that
  sandbox can't start there, and it closes `.git`, where the agent has to commit. The wall is the box
  (`MishkaRunner.Box`), and no agent is started without one.

  The prompt goes in through the program's input and the hub's token through a file, since every program of
  the machine can read a command line. The key is `CODEX_API_KEY` of this program's own environment.

  Codex tells tokens and no dollars, so it can't keep a limit in dollars.
  """

  @behaviour MishkaRunner.Agent

  @hub "mishka"

  @impl true
  def key, do: "codex"

  @impl true
  def program, do: "codex"

  @impl true
  def counts_money?, do: false

  @impl true
  def keeps, do: ["CODEX_API_KEY"]

  @impl true
  def env(task), do: [{"CODEX_HOME", task.config}]

  @impl true
  def files(task), do: %{"config.toml" => settings(task)}

  # A JSON string is a string of TOML too.
  defp settings(task) do
    """
    approval_policy = "never"
    web_search = "disabled"
    check_for_update_on_startup = false
    project_doc_max_bytes = 0

    [analytics]
    enabled = false

    [features]
    hooks = false

    [skills]
    include_instructions = false

    [skills.bundled]
    enabled = false

    [shell_environment_policy]
    inherit = "core"

    [projects.#{JSON.encode!(task.work)}]
    trust_level = "untrusted"
    #{hub(task)}\
    """
  end

  defp hub(%{token: nil}), do: ""

  defp hub(task) do
    """

    [mcp_servers.#{@hub}]
    url = #{JSON.encode!(task.hub)}
    http_headers = { Authorization = #{JSON.encode!("Bearer " <> task.token)} }
    default_tools_approval_mode = "approve"
    """
  end

  @impl true
  def args(task) do
    ~w(exec --json --strict-config --ignore-rules --sandbox danger-full-access) ++
      conversation(task) ++ ["-"]
  end

  defp conversation(%{resume?: true, session: id}), do: ["resume", id]
  defp conversation(_new), do: []

  @impl true
  def read(%{"type" => "thread.started", "thread_id" => id}), do: [{:session_started, id}]

  # Its own turn is the whole run, so each thing it says or does is one of ours.
  def read(%{"type" => "item.started", "item" => %{"id" => id} = item}),
    do: item |> does() |> turn(id)

  def read(%{"type" => "item.completed", "item" => %{"id" => id} = item}),
    do: item |> did() |> turn(id)

  def read(%{"type" => "turn.completed"}), do: [{:run_completed, ""}]

  def read(%{"type" => "turn.failed", "error" => %{"message" => why}}) when is_binary(why),
    do: [{:run_failed, why}]

  def read(%{"type" => "error", "message" => why}) when is_binary(why), do: [{:run_failed, why}]
  def read(_other), do: []

  defp turn([], _id), do: []
  defp turn(events, id), do: [{:turn_started, id} | events]

  defp does(%{"type" => "command_execution", "command" => command}),
    do: [{:tool_call, "Shell: #{command}"}]

  defp does(%{"type" => "mcp_tool_call", "server" => @hub, "tool" => tool}),
    do: [{:tool_call, "Hub: #{tool}"}]

  defp does(_other), do: []

  defp did(%{"type" => "agent_message", "text" => text}), do: [{:output_text_final, text}]

  defp did(%{"type" => "file_change", "changes" => changes}) when is_list(changes),
    do: [{:tool_call, "Edit: #{Enum.map_join(changes, ", ", & &1["path"])}"}]

  defp did(_other), do: []
end
