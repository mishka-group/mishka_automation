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
end
