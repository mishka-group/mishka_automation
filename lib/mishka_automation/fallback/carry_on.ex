# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Fallback.CarryOn do
  @moduledoc "The core fallback `carry_on`: goes on along the group's normal pipes, handing the failure on."
  use MishkaAutomation.Fallback,
    key: "carry_on",
    label: "Carry on",
    summary: "Goes on as if the group had ended, handing its failure on."

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def compile(_group, %{carry_on: to}) when is_binary(to), do: %{steps: [], edges: [], entry: to}

  def compile(group, _context) do
    done =
      group
      |> Parts.made_step(
        "done",
        "caught",
        plain("default", gettext_noop("{$group}: carry on"), group: group.name)
      )
      |> Map.put(:settings, %{"group" => group.name})

    %{steps: [done], edges: [], entry: done.id}
  end
end
