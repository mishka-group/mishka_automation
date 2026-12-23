# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Box.Container do
  @moduledoc "A container with a read-only root and no socket of its runtime."
  use MishkaAutomation.Coding.Box,
    key: "container",
    label: "Container",
    summary: "A container of its own for each run."

  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def needs, do: gettext("This needs a runner on a machine with a container runtime.")
end
