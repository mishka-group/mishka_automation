# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.CatalogCellsTest do
  @moduledoc "The one way a model's prices are written."
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Settings.CatalogCells

  doctest CatalogCells

  test "both prices are written, one alone says the other is not known, none is one sentence" do
    assert "$2.5 in · $10 out" == words(CatalogCells.prices(2.5, Decimal.new("10.00")))
    assert "$2 in · not known out" == words(CatalogCells.prices(2, nil))
    assert "price not known" == words(CatalogCells.prices(nil, nil))
  end

  defp words(text), do: String.replace(text, ~r/[\x{2066}-\x{2069}]/u, "")
end
