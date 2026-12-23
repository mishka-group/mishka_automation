# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Tools do
  @moduledoc """
  The tools a bot may be given (#59, "What it may use"), each with the permission its account holds
  for it.

  A bot reads only, for now: searching the site's notes. Tools that write come with their own policy
  for each bot, and a card before what they change.

  Who gives a tool must hold its permission too (`beyond/2`), so making a bot never gives anybody more
  than they have.
  """

  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @needs %{"knowledge.search" => "admin:dashboard:automation:knowledge"}

  @doc "The names of the tools, as the MCP hub knows them."
  @spec all() :: [String.t()]
  def all, do: Map.keys(@needs)

  @doc "The permissions an account needs for `tools`, a tool that is not one of `all/0` for none."
  @spec permissions([String.t()]) :: [String.t()]
  def permissions(tools), do: @needs |> Map.take(tools) |> Map.values() |> Enum.uniq()

  @doc "The tools of `tools` that `person` may not use themselves, so may not give."
  @spec beyond([String.t()], map() | nil) :: [String.t()]
  def beyond(_tools, nil), do: []

  def beyond(tools, person) do
    case AdminSite.master?(person) do
      true -> []
      false -> Enum.reject(tools, &holds?(person, @needs[&1]))
    end
  end

  defp holds?(_person, nil), do: false

  defp holds?(person, permission),
    do: AccessPermissions.match?(person, %{}, permissions: [permission])
end
