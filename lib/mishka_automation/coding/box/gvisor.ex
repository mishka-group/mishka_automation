# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Box.Gvisor do
  @moduledoc "A container whose system calls end in gVisor and never reach the kernel of the machine."
  use MishkaAutomation.Coding.Box,
    key: "gvisor",
    label: "gVisor",
    summary: "A container that never talks to the machine's own kernel.",
    strict?: true

  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def needs, do: gettext("This needs a runner on Linux with gVisor installed.")
end
