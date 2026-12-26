# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Numbers do
  @moduledoc "How the numbers of bots and of their teams are read: once for each site among the records."

  @doc """
  The numbers of each of `records`, in their order: `of_site` answers `{id, numbers}` for the ids of one site, and a
  record it does not name has `none`.
  """
  @spec by_site([map()], value, (String.t(), [String.t()] -> [{String.t(), value}])) :: [value]
        when value: map() | [map()]
  def by_site(records, none, of_site) do
    numbers =
      records
      |> Enum.group_by(& &1.site_id, & &1.id)
      |> Enum.flat_map(fn {site_id, ids} -> of_site.(site_id, ids) end)
      |> Map.new()

    Enum.map(records, &Map.get(numbers, &1.id, none))
  end
end
