# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.FailureRule.Continue do
  @moduledoc "The core failure rule `continue` (\"Carry on\"): a failure is noted and handed on; the group does not fail for it."
  use MishkaAutomation.FailureRule,
    key: "continue",
    label: "Carry on",
    summary: "The failure is noted and the rest goes on.",
    chain: :skip

  @impl true
  def on_failed(_counts, _options), do: :open
end
