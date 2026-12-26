# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.QuietTest do
  @moduledoc "When the quiet hours of a team end (`MishkaAutomation.Bots.Quiet`), in its examples."
  use ExUnit.Case, async: true

  doctest MishkaAutomation.Bots.Quiet, import: true
end
