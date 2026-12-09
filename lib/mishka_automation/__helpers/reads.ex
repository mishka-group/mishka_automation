# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.Reads do
  @moduledoc """
  Small pure functions for reading Ash data the way every page of the project does: who reads, and
  what a read gives back when it fails.
  """

  @doc """
  The options of a read for one user: the user as actor and their site as tenant. A master's
  `site_id` is `nil`, which reads across sites.
  """
  @spec reader(%{site_id: term()}) :: [actor: term(), tenant: term()]
  def reader(user), do: [actor: user, tenant: user.site_id]

  @doc """
  The counts an aggregate read gave, or an empty map when it failed.

      iex> MishkaAutomation.Helpers.Reads.counted({:ok, %{total: 3}})
      %{total: 3}
      iex> MishkaAutomation.Helpers.Reads.counted({:error, :nope})
      %{}
  """
  @spec counted({:ok, map()} | {:error, term()}) :: map()
  def counted({:ok, counts}), do: counts
  def counted({:error, _error}), do: %{}
end
