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
  | `{:run_completed, text}` | it says that it is done |
  | `{:run_limited, why}` | it stopped at a limit it was given |
  | `{:run_failed, why}` | it says what went wrong |
  | `{:session_gone, why}` | the conversation it should go on with is not there |
  | `{:run_refused, why}` | it may not go on, as when it runs with other rights than it was given |
  | `{:hub_lost, why}` | it has no tools of the site: it is started again when the site answers |

  A line it does not know gives no event. How a run ended is decided by the exit code of its program and by
  whether it handed in, and not by a line (`MishkaRunner.Session`). What it cost is counted by the door; an
  agent's own number is only told.

  An agent has no key and no token. It asks its model and the hub at the addresses `task` names, which are its
  door (`MishkaRunner.Door.Route`).
  """

  @typedoc """
  What an agent is started with. `session` is the id the conversation has or gets, `resume?` whether
  it is one to go on with, `model` the name it asks for and `wire` the key of how it is asked
  (`MishkaRunner.Door.Wire`). `door` is the address its door has in the box, with `/model` and `/hub` below it, and
  `hub?` whether there are tools of the site. `work` and `config` are the paths of the two folders as the agent
  sees them in its box.
  """
  @type task :: %{
          prompt: String.t(),
          session: String.t(),
          resume?: boolean(),
          model: String.t(),
          wire: String.t(),
          door: String.t(),
          hub?: boolean(),
          work: String.t(),
          config: String.t()
        }

  @type event ::
          {:session_started | :turn_started | :output_text_final | :tool_call, String.t()}
          | {:run_completed
             | :run_limited
             | :run_failed
             | :session_gone
             | :run_refused
             | :hub_lost, String.t()}
          | {:usage | :turn_cost, number()}

  @callback key() :: String.t()
  @doc "The name of its program."
  @callback program() :: String.t()
  @doc "The oldest version of it that is started."
  @callback least_version() :: String.t()
  @doc """
  What `MishkaRunner.Agent.Setting` takes when the machine's owner says nothing: any of `model`, `address`,
  `wire` and `key`, the name of the variable that holds the key.
  """
  @callback usual() :: %{optional(atom()) => String.t()}
  @doc "The name a question to the model's maker has for `model`."
  @callback asks(model :: String.t()) :: String.t()
  @doc """
  What it reads for `prompt`, which strangers may have written: a text for its model and nothing its program
  itself obeys.
  """
  @callback prompt(prompt :: String.t()) :: String.t()
  @doc "The environment it gets."
  @callback env(task()) :: [{String.t(), String.t()}]
  @doc """
  What stays in the task's `config` folder: the names that hold its conversations. Everything else is gone before
  the next start, since what it wrote for itself could change what it may do.
  """
  @callback keeps_between_tries() :: [String.t()]
  @doc "Files written to the task's `config` folder before it starts, by name."
  @callback files(task()) :: %{String.t() => String.t()}
  @doc "The arguments of its program. The prompt is not one of them: it reads it from its input."
  @callback args(task()) :: [String.t()]
  @doc "The events of one line it printed."
  @callback read(map()) :: [event()]

  @ours [MishkaRunner.Agents.ClaudeCode, MishkaRunner.Agents.Codex, MishkaRunner.Agents.OpenCode]

  @doc "Every agent of the config, by key."
  @spec all() :: %{String.t() => module()}
  def all do
    :mishka_runner |> Application.get_env(:agents, @ours) |> Map.new(&{&1.key(), &1})
  end

  @doc "The version of each agent that is in one of `boxes`, by key. What is installed beside them does not count."
  @spec found([module()]) :: %{String.t() => String.t()}
  def found(boxes) do
    agents = all()
    programs = for {_key, agent} <- agents, do: agent.program()
    versions = Enum.reduce(boxes, %{}, &Map.merge(&1.versions(programs), &2))

    for {key, agent} <- agents, version = versions[agent.program()], into: %{}, do: {key, version}
  end
end
