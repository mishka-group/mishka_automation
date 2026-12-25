# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.MachinePicker do
  @moduledoc """
  A draft names a machine for a step only when the person who saves it may see that machine and the workflow's
  project may send it work (`MishkaAutomation.Coding.Machines.Named.refused/4`), whoever they are and whatever
  door the draft came through. A machine the workflow named before is not asked about again: what changed since
  is said before the publish, and by the run.
  """

  use Ash.Resource.Validation

  alias Ash.Changeset
  alias MishkaAutomation.Coding.Machines.Named

  @impl true
  def validate(changeset, _opts, context) do
    of = %{
      site_id: changeset.tenant || Changeset.get_attribute(changeset, :site_id),
      project_id: Changeset.get_attribute(changeset, :project_id)
    }

    changeset
    |> Changeset.get_argument(:draft)
    |> Named.refused(changeset.data.draft, of, context.actor)
    |> case do
      nil -> :ok
      sentence -> {:error, field: :draft, message: sentence}
    end
  end
end
