# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Run.SiteLinesTest do
  @moduledoc """
  What the site's own lines of the log say in words. The lines themselves are read in the tests of
  what writes them.
  """

  use ExUnit.Case, async: true

  alias MishkaAutomation.Run.SiteLines
  alias MishkaCmsCore.Test.Text

  doctest SiteLines, only: [told: 3]

  test "what a coding agent told of one of the two says that it told no other" do
    assert 1 |> SiteLines.told(nil) |> Text.unmarked() == "1 turn, it told no cost"
    assert nil |> SiteLines.told(0.5) |> Text.unmarked() == "$0.50, it told no turns"
    assert 2 |> SiteLines.told("0.0123", 4) |> Text.unmarked() == "2 turns, $0.0123"
  end
end
