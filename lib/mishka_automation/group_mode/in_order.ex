# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.GroupMode.InOrder do
  @moduledoc "The core group mode `in_order` (the default): the members one after the other."
  use MishkaAutomation.GroupMode,
    key: "in_order",
    label: "In order",
    summary: "Runs its steps one after the other."

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def compile(group, members, _context), do: Parts.in_order(group, members)
end
