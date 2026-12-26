# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.LogFilter do
  @moduledoc """
  Keeps a primary `:logger` filter in place, for what must never reach a log
  (`MishkaAutomation.AI.Auth`, `MishkaAutomation.Helpers.JobLog`,
  `MishkaAutomationWeb.SecretPage`).
  """

  @doc """
  Adds the primary filter `filter` under `id` when it is missing: `:logger` drops a filter that
  raised once, so its user calls this each time it is about to need it. A read of a map when the
  filter is in place.
  """
  @spec ensure(:logger.filter_id(), {(:logger.log_event(), term() -> term()), term()}) :: :ok
  def ensure(id, filter) do
    case List.keymember?(:logger.get_primary_config().filters, id, 0) do
      true -> :ok
      false -> id |> :logger.add_primary_filter(filter) |> added()
    end
  end

  defp added(:ok), do: :ok
  defp added({:error, {:already_exist, _id}}), do: :ok
end
