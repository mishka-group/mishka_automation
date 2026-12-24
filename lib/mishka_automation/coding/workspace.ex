# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Workspace do
  @moduledoc """
  The rules of the place a site's code runs in (#24, #71): the names its box may reach. They go out
  signed with the work, so what runs keeps the list it started with.
  """

  @first ~w(hex.pm repo.hex.pm builds.hex.pm github.com)

  @doc "The only names a box of `site_id` may reach, each exact: a name never opens the ones under it."
  @spec hosts(String.t() | nil) :: [String.t()]
  def hosts(_site_id), do: @first
end
