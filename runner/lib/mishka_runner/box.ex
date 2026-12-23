# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Box do
  @moduledoc """
  Where an agent's program runs. A box is a module that turns the program and its arguments into a
  command that runs them inside it, so the agent sees the copy of the repository and nothing else of
  the machine: not this program's folder, and so not the machine's key.

      defmodule MyBox do
        @behaviour MishkaRunner.Box
        @impl true
        def key, do: "my_box"
        @impl true
        def ready?, do: System.find_executable("my-box") != nil
        @impl true
        def wrap({program, args}, folders), do: {"my-box", ["--at", folders.work, program | args]}
      end

  Boxes are the config `:mishka_runner, :boxes`. None ships yet, so a machine offers none and refuses
  work until it has one: an agent is never started outside a box.
  """

  @typedoc "The program and its arguments."
  @type command :: {String.t(), [String.t()]}

  @typedoc "The folders of the task: the copy of the repository, and the agent's own settings."
  @type folders :: %{work: String.t(), config: String.t()}

  @callback key() :: String.t()
  @doc "Whether this machine can use it now."
  @callback ready?() :: boolean()
  @callback wrap(command(), folders()) :: command()

  @doc "The boxes this machine has, by key."
  @spec all() :: %{String.t() => module()}
  def all do
    for box <- Application.get_env(:mishka_runner, :boxes, []), box.ready?(), into: %{} do
      {box.key(), box}
    end
  end
end
