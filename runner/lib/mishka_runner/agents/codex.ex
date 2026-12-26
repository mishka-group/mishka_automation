# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Agents.Codex do
  @moduledoc """
  Codex, run with nobody there (`codex exec`, its pages "Non-interactive mode", "Command line options",
  "Configuration reference" and "Agent approvals & security", read 2026-12-25).

  A repository is a stranger's, and its own settings can run commands. So the program is started in a
  way that takes nothing from it:

  | Setting | What it does |
  |---|---|
  | `CODEX_HOME` | the user's settings, sessions and login are the task's own |
  | `projects."<the copy>".trust_level = "untrusted"` | the repository's `.codex` folder is not read: no settings, hooks, rules or MCP servers of its own |
  | `--ignore-rules`, `features.hooks = false` | no rules and no hooks from anywhere else |
  | `features.apps`, `features.remote_plugin` | no apps and no plugins, which are asked past its own settings |
  | `project_doc_max_bytes = 0`, `skills` | no `AGENTS.md` and no skills |
  | `--strict-config` | a setting this version of Codex does not know ends it, instead of being left out in silence |
  | `model_provider`, `model_providers` | the model is asked at the door of the box, with no key |
  | `approval_policy = "never"` | nothing waits for an answer |
  | `mcp_servers` | one, the site's hub; it does not start without it |
  | `shell_environment_policy` | its shell gets what the box has: the way out and what the image sets. No key is in there |
  | `--skip-git-repo-check` | a task that changes no code has no repository |

  `--sandbox danger-full-access` turns off Codex's own sandbox, as its page asks inside a container: that
  sandbox can't start there, and it closes `.git`, where the agent has to commit. The wall is the box
  (`MishkaRunner.Box`), and no agent is started without one.

  The prompt goes in through the program's input, since every program of the machine can read a command line.
  The key is `CODEX_API_KEY` of this program's own environment, and stays there. Codex tells no dollars; the door
  counts them.

  An `error` line is often one that it tries again, so it is told and decides nothing.
  """

  @behaviour MishkaRunner.Agent

  @hub "mishka"

  @impl true
  def key, do: "codex"

  @impl true
  def program, do: "codex"

  @impl true
  def least_version, do: "0.180.0"

  @impl true
  def usual,
    do: %{address: "https://api.openai.com", wire: "openai_responses", key: "CODEX_API_KEY"}

  @impl true
  def asks(model), do: model

  @impl true
  def keeps_between_tries, do: ["sessions"]

  @doc "It loads the skill of the repository that a word after a dollar sign names, so these are taken apart."
  @impl true
  def prompt(prompt) do
    case String.replace(prompt, ~r/\$(?=[\p{L}\p{N}_:-])/u, "$ ") do
      ^prompt -> prompt
      apart -> "In this text a space was put after each dollar sign.\n\n" <> apart
    end
  end

  @impl true
  def env(task), do: [{"CODEX_HOME", task.config}]

  @impl true
  def files(task), do: %{"config.toml" => settings(task)}

  # A JSON string is a string of TOML too.
  defp settings(task) do
    """
    model = #{JSON.encode!(task.model)}
    model_provider = "#{@hub}"
    approval_policy = "never"
    web_search = "disabled"
    check_for_update_on_startup = false
    project_doc_max_bytes = 0

    [analytics]
    enabled = false

    [features]
    hooks = false
    apps = false
    remote_plugin = false

    [model_providers.#{@hub}]
    name = "The door"
    base_url = #{JSON.encode!(task.door <> "/model/v1")}
    wire_api = "responses"
    supports_websockets = false

    [model_providers.#{@hub}.capabilities]
    remote_compaction = "unsupported"

    [skills]
    include_instructions = false

    [skills.bundled]
    enabled = false

    [shell_environment_policy]
    inherit = "all"

    [projects.#{JSON.encode!(task.work)}]
    trust_level = "untrusted"
    #{hub(task)}\
    """
  end

  defp hub(%{hub?: false}), do: ""

  # Its usual minute is less than the site's checks take.
  defp hub(task) do
    """

    [mcp_servers.#{@hub}]
    url = #{JSON.encode!(task.door <> "/hub")}
    required = true
    startup_timeout_sec = 30
    tool_timeout_sec = 900
    default_tools_approval_mode = "approve"
    """
  end

  @impl true
  def args(task) do
    ~w(exec --json --strict-config --ignore-rules --skip-git-repo-check) ++
      ~w(--sandbox danger-full-access) ++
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

  def read(%{"type" => "error", "message" => why}) when is_binary(why),
    do: [{:output_text_final, why}]

  def read(_other), do: []

  defp turn([], _id), do: []
  defp turn(events, id), do: [{:turn_started, id} | events]

  defp does(%{"type" => "command_execution", "command" => command}),
    do: [{:tool_call, "Shell: #{command}"}]

  defp does(%{"type" => "mcp_tool_call", "server" => @hub, "tool" => tool}),
    do: [{:tool_call, "Hub: #{tool}"}]

  defp does(_other), do: []

  defp did(%{"type" => "agent_message", "text" => text}), do: [{:output_text_final, text}]

  defp did(%{"type" => "file_change", "changes" => changes} = item) when is_list(changes) do
    what = if item["status"] == "failed", do: "Edit that failed", else: "Edit"
    [{:tool_call, "#{what}: #{Enum.map_join(changes, ", ", & &1["path"])}"}]
  end

  defp did(_other), do: []
end
