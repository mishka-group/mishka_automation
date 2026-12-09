# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Helpers do
  @moduledoc """
  Small pure functions the Builder's audit, document, insights and trigger parts share.
  """

  @doc """
  What a map holds under a key, which the Builder keeps as an atom in one place and as text in
  another: the atom key first, then the text one.

      iex> MishkaAutomationWeb.Builder.Helpers.field(%{"data" => 1}, :data)
      1
      iex> MishkaAutomationWeb.Builder.Helpers.field(%{data: 2}, :data)
      2
  """
  @spec field(map(), atom()) :: term()
  def field(%{} = item, key), do: Map.get(item, key) || Map.get(item, Atom.to_string(key))
end
