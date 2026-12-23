# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.GroupMode.Together do
  @moduledoc "The core group mode `together`: every member at once; a join waits for them."
  use MishkaAutomation.GroupMode,
    key: "together",
    label: "Together",
    summary: "Runs its steps at the same time and waits for them."

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def compile(group, members, %{rules: rules}), do: Parts.together(group, members, rules)

  @impl true
  def hands_on,
    do:
      "A later group reads each of its steps by the step's own id, and steps.<group>__join.output: a list, one entry a step, each with status (ok, failed or skipped), output and error."
end
