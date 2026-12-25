# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Box do
  @moduledoc """
  Where a stranger's program runs: an agent, or the checks of what it handed in. A box is a module
  that turns the program and its arguments into a command that runs them inside it. They see the
  folders they are given and nothing else of the machine: not this program's folder, and so not the
  machine's key.

      defmodule MyBox do
        @behaviour MishkaRunner.Box
        @impl true
        def key, do: "my_box"
        @impl true
        def ready?, do: System.find_executable("my-box") != nil
        @impl true
        def reach, do: :nothing
        @impl true
        def versions(_programs), do: %{}
        @impl true
        def inside(folders), do: Map.new(folders, fn {name, _path} -> {name, "/\#{name}"} end)
        @impl true
        def wrap({program, args}, place), do: {"my-box", ["--at", place.folders.work, program | args]}
        @impl true
        def clear(_owner, _work), do: :ok
      end

  Boxes are the config `:mishka_runner, :boxes`. `MishkaRunner.Boxes.Container` ships. Work runs in the
  box it names or not at all: a machine that lacks it says so, and never takes another one instead.
  """

  @typedoc "The program and its arguments."
  @type command :: {String.t(), [String.t()]}

  @typedoc "Folders by name. The box starts the program in `work`; `home`, when given, is its home."
  @type folders :: %{required(:work) => String.t(), optional(atom()) => String.t()}

  @typedoc """
  What a box is made for: the `owner` (this runner's folder) and the `work` it belongs to, so it is
  found again; the `folders` it gets; the paths in one of them it may only read (`closed`); the names of
  the `env` that are handed on, one that is not in our own environment with its value; and the folder of
  its `door` (`MishkaRunner.Door`), or nothing when it goes nowhere. A value is never on a command line:
  everyone can read that.
  """
  @type place :: %{
          owner: String.t(),
          work: String.t(),
          folders: folders(),
          closed: [{atom(), String.t()}],
          env: [String.t() | {String.t(), String.t()}],
          door: String.t() | nil
        }

  @callback key() :: String.t()
  @doc "Whether this machine can use it now."
  @callback ready?() :: boolean()
  @doc "What an agent in it reaches: nothing, or its model and the hosts the work lists."
  @callback reach() :: :nothing | :listed
  @doc "The versions of those of `programs` that are in it."
  @callback versions(programs :: [String.t()]) :: %{String.t() => String.t()}
  @doc "The same folders as the program inside sees them."
  @callback inside(folders()) :: folders()
  @doc """
  The command that runs `command` in it. With a `door` the program finds it as its HTTPS proxy, or
  does not start: exit code 125. A box that has to be made first is made here, so the process that asks
  is the one that clears, or one that it waits for: a box made after `clear/2` is never found again.
  """
  @callback wrap(command(), place()) :: command()
  @doc "Ends and removes what is left of the boxes of `owner`, or of one `work` of it."
  @callback clear(owner :: String.t(), work :: String.t() | nil) :: :ok

  @doc "Every box of the config, by key."
  @spec known() :: %{String.t() => module()}
  def known do
    :mishka_runner
    |> Application.get_env(:boxes, [MishkaRunner.Boxes.Container])
    |> Map.new(&{&1.key(), &1})
  end

  @doc "The boxes this machine can use now, by key."
  @spec all() :: %{String.t() => module()}
  def all, do: Map.filter(known(), fn {_key, box} -> box.ready?() end)
end
