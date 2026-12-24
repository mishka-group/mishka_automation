# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.HoldsTest do
  @moduledoc "The rule that a text holds others (#330): whatever their capital letters."

  use ExUnit.Case, async: true

  doctest MishkaAutomation.Evals.Check.Holds
end
