# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeColour.Purple do
  @moduledoc "The core pipe colour `purple`, the builder's `--pb-purple` tokens, which follow dark mode."
  use MishkaAutomation.PipeColour,
    key: "purple",
    label: "Purple",
    summary: "A purple line.",
    colours: %{
      line: "var(--pb-purple-solid)",
      fill: "var(--pb-purple-soft)",
      border: "var(--pb-purple-line)",
      ink: "var(--pb-purple)"
    }
end
