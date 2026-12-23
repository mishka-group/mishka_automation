# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.Held do
  @moduledoc """
  A message goes only to an agent that is there: the task it is for is of its site and a machine
  holds it. One read.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.CodingTask

  @impl true
  def validate(changeset, _opts, _context) do
    id = Ash.Changeset.get_attribute(changeset, :task_id)

    CodingTask
    |> Ash.Query.filter(id == ^id and state in ^CodingTask.held())
    |> Ash.exists?(tenant: changeset.to_tenant, authorize?: false)
    |> case do
      true -> :ok
      false -> {:error, field: :text, message: gettext("No agent has this task now.")}
    end
  end
end
