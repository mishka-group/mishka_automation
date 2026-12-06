# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Fallback.Fail do
  @moduledoc "The core fallback `fail`: the run fails now, even when an \"If it fails\" pipe exists."
  use MishkaAutomation.Fallback,
    key: "fail",
    label: "Stop the run",
    summary: "The run fails with the group's error."

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def compile(group, context), do: Parts.stop(group, context)
end
