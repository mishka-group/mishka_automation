# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.ToDoDone do
  @moduledoc """
  Refuses to make a workflow live while an item of its to-do list is open
  (`MishkaAutomation.Workflow.ToDo`, #56: "A workflow without a first try or someone who answers
  its cards cannot go live"). It reads the list without authorization: a sandbox run the person
  may not see still counts as a try.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def validate(changeset, _opts, _context) do
    workflow = Ash.load!(changeset.data, [:to_do], tenant: changeset.tenant, authorize?: false)

    case MishkaAutomation.Workflow.ToDo.done?(workflow.to_do) do
      true ->
        :ok

      false ->
        {:error, field: :id, message: gettext("Finish the open things first, then publish it.")}
    end
  end
end
