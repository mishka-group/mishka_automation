# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.ToDo do
  @moduledoc """
  A workflow's `to_do`: what it still needs before it is published, Automation's items and every
  plugin's (`MishkaAutomation.Workflow.ToDo`). It loads the draft, its problems and whether a
  sandbox run of it started, with the rows of the page's one read.
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Workflow.ToDo

  @impl true
  def load(_query, _opts, _context), do: ToDo.loads()

  @impl true
  def calculate(workflows, _opts, _context), do: Enum.map(workflows, &ToDo.items/1)
end
