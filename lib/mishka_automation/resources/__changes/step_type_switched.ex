# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.StepTypeSwitched do
  @moduledoc """
  Says that a step type was turned off or on (`MishkaAutomation.StepTypeSwitch`): the telemetry
  event `[:mishka_cms, :automation_step_type, :switched]` once the row is written.
  """

  use Ash.Resource.Change

  @switched [:mishka_cms, :automation_step_type, :switched]

  @doc "The telemetry event of a switched step type."
  @spec event() :: [atom()]
  def event, do: @switched

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, switch ->
      :telemetry.execute(@switched, %{count: 1}, %{
        site_id: switch.site_id,
        key: switch.key,
        off: switch.off
      })

      {:ok, switch}
    end)
  end
end
