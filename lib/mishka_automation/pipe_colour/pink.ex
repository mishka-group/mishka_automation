# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeColour.Pink do
  @moduledoc "The core pipe colour `pink`, the builder's `--pb-pink` tokens, which follow dark mode."
  use MishkaAutomation.PipeColour,
    key: "pink",
    label: "Pink",
    summary: "A pink line.",
    colours: %{
      line: "var(--pb-pink-solid)",
      fill: "var(--pb-pink-soft)",
      border: "var(--pb-pink-line)",
      ink: "var(--pb-pink)"
    }
end
