# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.TellUndelivered do
  @moduledoc """
  An effect failed for good (`MishkaAutomation.Effect` `:fail`): its step type hears why
  (`c:MishkaAutomation.StepType.undelivered/3`), when it says anything about it.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Plugins

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, effect ->
      with {:ok, module} <- Plugins.fetch(:step_types, effect.kind),
           true <- function_exported?(module, :undelivered, 3) do
        given = Map.take(effect, [:site_id, :run_id, :step_run_id, :key])
        module.undelivered(effect.payload, given, effect.error)
      end

      {:ok, effect}
    end)
  end
end
