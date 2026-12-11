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

  @doc """
  The name of one count of an aggregate read, which `Ash.aggregate/3` takes only as an atom:
  `prefix` and `part` joined by `_`. `part` is a value the code itself lists (a state, a level, a
  kind) or a position in a list it read, never text a person typed, so the atoms it makes are as
  few as those values; that is why the one interpolation here is Sobelow's to skip, and every
  count's name is made here.

      iex> MishkaAutomation.Helpers.Reads.key(:level, :error)
      :level_error
      iex> MishkaAutomation.Helpers.Reads.key(:alert, 2)
      :alert_2
  """
  @spec key(atom(), atom() | non_neg_integer()) :: atom()
  # sobelow_skip ["DOS.BinToAtom"]
  def key(prefix, part)
      when is_atom(prefix) and (is_atom(part) or (is_integer(part) and part >= 0)),
      do: :"#{prefix}_#{part}"
end
