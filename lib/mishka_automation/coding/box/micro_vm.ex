# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Box.MicroVm do
  @moduledoc "A small virtual machine for each run. No runner of Automation starts one yet."
  use MishkaAutomation.Coding.Box,
    key: "microvm",
    label: "microVM",
    summary: "A small virtual machine for each run.",
    strict?: true

  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def needs, do: gettext("No runner of this site has a microVM host.")
end
