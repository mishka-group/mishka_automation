# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.HubPathGroup do
  @moduledoc """
  A test extension's built-in MCP on `"hub:groups"` whose address is not its key, as File seller's
  is (`file_seller` at `/mcp/file-seller`): `shop_desk` at `/mcp/shop-desk`.
  """

  @doc "The group this hook adds."
  @spec group() :: map()
  def group,
    do: %{
      key: "shop_desk",
      path: "shop-desk",
      label: "Shop desk",
      summary: "A test shop's desk.",
      open_to: :staff,
      apps: [:mishka_automation]
    }

  def call(%{groups: groups} = data) when is_list(groups),
    do: {:reply, %{data | groups: groups ++ [group()]}}

  def call(data), do: {:reply, data}
end
