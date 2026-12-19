# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeColour.Green do
  @moduledoc "The core pipe colour `ok`, the workflow's green: the default of a success path."
  use MishkaAutomation.PipeColour,
    key: "ok",
    label: "Green",
    summary: "A green line."
end
