# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.Helpers do
  @moduledoc """
  Small pure functions the table templates share.
  """

  @doc """
  What a table's filter holds, from the state a table keeps: the typed or chosen text; `nil` when
  the filter is empty or not there.

      iex> alias MishkaAutomationWeb.Templates.Helpers
      iex> Helpers.filter_value(%{filter_values: %{q: "digest"}}, :q)
      "digest"
      iex> Helpers.filter_value(%{filter_values: %{q: ""}}, :q)
      nil
  """
  @spec filter_value(%{filter_values: map()}, atom()) :: String.t() | nil
  def filter_value(state, name) do
    case state.filter_values do
      %{^name => value} when is_binary(value) and value != "" -> value
      _none -> nil
    end
  end
end
