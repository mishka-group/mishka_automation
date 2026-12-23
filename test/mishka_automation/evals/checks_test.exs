# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.FoundWithinTest do
  use MishkaAutomation.Test.CheckCase,
    check: MishkaAutomation.Knowledge.Eval.FoundWithin,
    options: %{any_of: [%{title: "Refunds"}], within: 1},
    pass: %{hits: [%{title: "Refunds"}], words: nil, unranked: nil},
    fail: %{hits: [%{title: "Parcels"}, %{title: "Refunds"}], words: [], unranked: nil}
end
