# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeColour.Amber do
  @moduledoc "The core pipe colour `loop`, the workflow's amber: only a loop's, never offered for a forward line."
  use MishkaAutomation.PipeColour,
    key: "loop",
    label: "Amber",
    summary: "The loop's amber line.",
    pickable: false

  alias MishkaAutomation.PipeColour

  # The amber the canvas draws a loop in, light and dark (`--pb-warning-solid-3`).
  @amber ["#e0a23a", "#8d5902"]

  @impl true
  def too_close?(hex), do: Enum.any?(@amber, &(PipeColour.distance(hex, &1) < 60))
end
