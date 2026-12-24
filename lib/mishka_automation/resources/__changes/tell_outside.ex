# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.TellOutside do
  @moduledoc """
  `MishkaAutomation.Wait :tell_outside`: the step type of a closed wait hears it with the wait's key
  (`c:MishkaAutomation.StepType.outside_closed/2`). A type that has no such function, or is not
  installed any more, is told nothing.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Plugins

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, wait ->
      with {:ok, module} <- Plugins.fetch(:step_types, wait.outside_type),
           true <- function_exported?(module, :outside_closed, 2),
           do: module.outside_closed(wait.outside_key, wait.site_id)

      {:ok, wait}
    end)
  end
end
