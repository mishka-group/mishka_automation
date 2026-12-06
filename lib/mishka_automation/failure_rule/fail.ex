# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.FailureRule.Fail do
  @moduledoc "The core failure rule `fail` (the default, shown as \"Stop\"): one failure fails the group at once."
  use MishkaAutomation.FailureRule,
    key: "fail",
    label: "Stop",
    summary: "The group stops at once and has failed; the other branches are skipped.",
    chain: :stop

  @impl true
  def on_failed(_counts, _options), do: :close
end
