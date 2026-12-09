# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Library.Helpers do
  @moduledoc """
  Small pure functions the Library pages share.
  """

  @doc """
  How loose a tool's policy is, so two policies compare: `:alone` (runs by itself) is 0, `:ask`
  (asks a person first) is 1, `:never` is 2.

      iex> MishkaAutomationWeb.Live.Admin.Dashboard.Library.Helpers.rank(:ask)
      1
  """
  @spec rank(:alone | :ask | :never) :: 0 | 1 | 2
  def rank(:alone), do: 0
  def rank(:ask), do: 1
  def rank(:never), do: 2
end
