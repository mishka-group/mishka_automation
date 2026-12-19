# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeColour.Red do
  @moduledoc "The core pipe colour `no`, the workflow's red: the default of a failure path."
  use MishkaAutomation.PipeColour,
    key: "no",
    label: "Red",
    summary: "A red line."
end
