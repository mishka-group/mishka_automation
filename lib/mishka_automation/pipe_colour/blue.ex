# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeColour.Blue do
  @moduledoc "The core pipe colour `blue`, the builder's `--pb-focus-cool` tokens: the default of a condition line."
  use MishkaAutomation.PipeColour,
    key: "blue",
    label: "Blue",
    summary: "A blue line.",
    colours: %{
      line: "var(--pb-focus-cool-solid)",
      fill: "var(--pb-focus-cool-soft)",
      border: "var(--pb-focus-cool-line)",
      ink: "var(--pb-focus-cool)"
    }
end
