# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.NodeTable do
  @moduledoc """
  A node's memory table that a small process owns and every caller reads and writes itself
  (`MishkaAutomation.AI.Limits`, `MishkaAutomation.Spend.InFlight`): the owner is started on the
  first use under `MishkaAutomation.Engine.Instances`, and nobody waits on it after that.
  """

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
