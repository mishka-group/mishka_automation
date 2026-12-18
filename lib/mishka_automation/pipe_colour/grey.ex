# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeColour.Grey do
  @moduledoc "The core pipe colour `plain`, the workflow's grey: the default of an Otherwise line."
  use MishkaAutomation.PipeColour,
    key: "plain",
    label: "Grey",
    summary: "A quiet grey line."
end
