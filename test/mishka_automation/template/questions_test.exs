# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.QuestionsTest do
  @moduledoc """
  The connection a template's first step starts with: the one it names, else the only one of its kind the
  person may use, else none, so that the person picks.
  """
  use ExUnit.Case, async: true

  doctest MishkaAutomation.Template.Questions
end
