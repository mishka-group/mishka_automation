# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Templates.Core do
  @moduledoc """
  The templates Automation ships itself (`MishkaAutomation.Template`), listed before every
  extension's.
  """

  @doc "The core's template modules, in the gallery's order."
  @spec templates() :: [module()]
  def templates, do: []
end
