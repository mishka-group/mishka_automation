# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.EnricherTest do
  @moduledoc "The words an enricher reads of an item's pieces."
  use ExUnit.Case, async: true
  doctest MishkaAutomation.Knowledge.Enricher

  alias MishkaAutomation.Knowledge.Enricher

  test "pieces under other headings each have theirs, and no piece is no words" do
    pieces = [
      %{text: "Welcome."},
      %{text: "14 days.", overlap: 0, heading_path: ["Shop", "Refunds"]},
      %{text: "By post.", overlap: 0, heading_path: ["Shop", "Parcels"]}
    ]

    assert Enricher.text(pieces) ==
             "Welcome.\n\nShop\n\nRefunds\n\n14 days.\n\nShop\n\nParcels\n\nBy post."

    assert Enricher.text([]) == ""
  end
end
