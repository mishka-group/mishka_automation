# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.StartShadow do
  @moduledoc """
  Fills a new `MishkaAutomation.PromptShadow` with what the draft asks the step's model
  (`MishkaAutomation.Learning.Shadow.begun/3`), or refuses it with why it cannot run in shadow. It reads as
  the action begins, inside its transaction.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Learning.Shadow

  @impl true
  def change(changeset, _opts, _context) do
    Changeset.before_action(changeset, fn changeset ->
      workflow_id = Changeset.get_attribute(changeset, :workflow_id)
      step_id = Changeset.get_attribute(changeset, :step_id)

      case Shadow.begun(workflow_id, step_id, changeset.tenant) do
        {:ok, fields} -> Changeset.force_change_attributes(changeset, fields)
        {:error, sentence} -> Changeset.add_error(changeset, field: :step_id, message: sentence)
      end
    end)
  end
end
