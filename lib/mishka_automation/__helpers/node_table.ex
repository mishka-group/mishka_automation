# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.NodeTable do
  @moduledoc """
  A node's memory table that a small process owns and every caller reads and writes itself
  (`MishkaAutomation.AI.Limits`): the owner is started on the
  first use under `MishkaAutomation.Engine.Instances`, and nobody waits on it after that.

  Each node counts alone, so a limit every node counts is shared out between them (`share/2`):
  together they stay under it with no query and no word between nodes.
  """

  @doc "How many nodes run now, as this one sees them: itself and those it is connected to."
  @spec nodes() :: pos_integer()
  def nodes, do: length(Node.list()) + 1

  @doc """
  What one of `nodes` nodes takes of `limit`: an equal part, at least 1.

      iex> MishkaAutomation.Helpers.NodeTable.share(600, 3)
      200
      iex> MishkaAutomation.Helpers.NodeTable.share(2, 3)
      1
  """
  @spec share(pos_integer(), pos_integer()) :: pos_integer()
  def share(limit, nodes), do: limit |> div(nodes) |> max(1)

  @doc """
  Makes sure the table `table` exists: when it does not, starts `owner` (a child spec module
  whose `init/1` makes it) and waits until it did. No call to the owner once the table exists.
  """
  @spec ensure(atom(), module()) :: :ok
  def ensure(table, owner) do
    case :ets.whereis(table) do
      :undefined ->
        started(DynamicSupervisor.start_child(MishkaAutomation.Engine.Instances, owner))

      _table ->
        :ok
    end
  end

  defp started({:ok, _pid}), do: :ok

  defp started({:error, {:already_started, pid}}) do
    _waited = :sys.get_state(pid)
    :ok
  end
end
