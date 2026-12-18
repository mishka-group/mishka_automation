# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeColour.Teal do
  @moduledoc "The core pipe colour `teal`, the builder's `--pb-teal` tokens, which follow dark mode."
  use MishkaAutomation.PipeColour,
    key: "teal",
    label: "Teal",
    summary: "A teal line.",
    colours: %{
      line: "var(--pb-teal-solid)",
      fill: "var(--pb-teal-soft)",
      border: "var(--pb-teal-line)",
      ink: "var(--pb-teal)"
    }
end
