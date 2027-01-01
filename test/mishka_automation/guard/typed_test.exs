# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.TypedTest do
  @moduledoc "Which values of a step's answer are typed: see `MishkaAutomation.Guard.WordsTest` for what the engine makes of them."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Guard.Typed

  doctest Typed
end
