# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Agent do
  @moduledoc """
  A coding agent this program can start: a module that knows the agent's own program, how it is
  asked to do a task or to go on with one, and how to read the JSON lines it prints. The config
  `:mishka_runner, :agents` lists them; `MishkaRunner.Agents.ClaudeCode`, `Codex` and `OpenCode` ship.

  `read/1` turns one line into events with the names of jido_harness, so an adapter of that package
  can take the place of one of ours:

  | Event | Payload |
  |---|---|
  | `{:session_started, id}` | the agent's own id of the conversation |
  | `{:turn_started, id}` | an answer of the model began, or the next thing it does; the same id again is the same turn |
  | `{:output_text_final, text}` | what the agent wrote |
  | `{:tool_call, text}` | a tool it uses, in one line |
  | `{:usage, dollars}` | what the whole conversation cost so far, as the agent counts it |
  | `{:turn_cost, dollars}` | what this turn cost, for an agent that does not add them up |
  | `{:run_completed, text}` | it is done |
  | `{:run_limited, why}` | it stopped at a limit it was given |
  | `{:run_failed, why}` | it ended with an error |

  A line it does not know gives no event.
  """

  @typedoc """
  What an agent is started with. `session` is the id the conversation has or gets, `resume?` whether
  it is one to go on with, `dollars` what is left to spend, `token` opens the hub's tools. `work` and
  `config` are the paths of the two folders as the agent sees them in its box.
  """
  @type task :: %{
          prompt: String.t(),
          session: String.t(),
          resume?: boolean(),
          dollars: number() | nil,
          hub: String.t(),
          token: String.t() | nil,
          work: String.t(),
          config: String.t()
        }

  @type event ::
          {:session_started | :turn_started | :output_text_final | :tool_call, String.t()}
          | {:run_completed | :run_limited | :run_failed, String.t()}
          | {:usage | :turn_cost, number()}

  @callback key() :: String.t()
  @doc "The name of its program."
  @callback program() :: String.t()
  @doc "Whether it says what it costs. One that does not gets no task with a limit in dollars."
  @callback counts_money?() :: boolean()
  @doc "The names of this program's own environment that are handed on, such as the model's key."
  @callback keeps() :: [String.t()]
  @doc "Environment it gets besides those."
  @callback env(task()) :: [{String.t(), String.t()}]
  @doc "Files written to the task's `config` folder before it starts, by name."
  @callback files(task()) :: %{String.t() => String.t()}
  @doc "The arguments of its program. The prompt is not one of them: it reads it from its input."
  @callback args(task()) :: [String.t()]
  @doc "The events of one line it printed."
  @callback read(map()) :: [event()]

  @ours [MishkaRunner.Agents.ClaudeCode, MishkaRunner.Agents.Codex, MishkaRunner.Agents.OpenCode]

  @doc "The agents this machine has, by key: each configured one whose program is installed."
  @spec all() :: %{String.t() => module()}
  def all do
    for agent <- Application.get_env(:mishka_runner, :agents, @ours),
        System.find_executable(agent.program()),
        into: %{},
        do: {agent.key(), agent}
  end
end
