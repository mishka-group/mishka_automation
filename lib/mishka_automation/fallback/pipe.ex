# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Fallback.Pipe do
  @moduledoc "The core fallback `pipe` (the default): the group's \"If it fails\" pipe; with none, the run fails with the group's error."
  use MishkaAutomation.Fallback,
    key: "pipe",
    label: "Take the If-it-fails pipe",
    summary: "Goes on along the group's failure pipe; with none, the run fails."

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def compile(_group, %{error_pipe: to}) when is_binary(to),
    do: %{steps: [], edges: [], entry: to}

  def compile(group, context), do: Parts.stop(group, context)
end
