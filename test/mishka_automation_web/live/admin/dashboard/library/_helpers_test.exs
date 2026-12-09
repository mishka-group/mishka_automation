# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Library.HelpersTest do
  @moduledoc """
  A tool's policies compare by how loose they are.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Live.Admin.Dashboard.Library.Helpers

  doctest MishkaAutomationWeb.Live.Admin.Dashboard.Library.Helpers

  describe "rank/1" do
    test "alone is the loosest, never the strictest" do
      assert Helpers.rank(:alone) < Helpers.rank(:ask)
      assert Helpers.rank(:ask) < Helpers.rank(:never)
      assert Enum.map([:alone, :ask, :never], &Helpers.rank/1) == [0, 1, 2]
    end
  end
end
