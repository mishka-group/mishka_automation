# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Test.OpenBox do
  @moduledoc "A box that holds nothing back and reaches everything, for the stand-in agents only."

  @behaviour MishkaRunner.Box

  @impl true
  def key, do: "open"

  @impl true
  def ready?, do: true

  @impl true
  def reach, do: :listed

  # Every agent at the oldest version that works, but for what a test says with `versions/2`.
  @impl true
  def versions(programs) do
    for {_key, agent} <- MishkaRunner.Agent.all(), into: %{} do
      {agent.program(), agent.least_version()}
    end
    |> Map.merge(Application.get_env(:mishka_runner, __MODULE__, %{}))
    |> Map.take(programs)
    |> Map.reject(fn {_program, version} -> version == nil end)
  end

  @doc "Has `program` at another `version` for one test, or not at all."
  def versions(program, version) do
    Application.put_env(:mishka_runner, __MODULE__, %{program => version})
    ExUnit.Callbacks.on_exit(fn -> Application.delete_env(:mishka_runner, __MODULE__) end)
  end

  @impl true
  def inside(folders), do: folders

  @impl true
  def wrap({program, args}, place),
    do:
      {"sh", ["-c", ~s(cd "$1" && shift && exec "$@"), "sh", place.folders.work, program | args]}

  @impl true
  def clear(_owner, _work), do: :ok
end
