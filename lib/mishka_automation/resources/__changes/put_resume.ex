# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutResume do
  @moduledoc """
  Puts a wait's answer in the data of the run (or the branch) that waited, under `"resume"`
  (`step_id`, `visit`, `payload`), where `MishkaAutomation.Engine.Walk` hands it to that step when
  it runs again.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    resume = %{
      "step_id" => Ash.Changeset.get_argument(changeset, :step_id),
      "visit" => Ash.Changeset.get_argument(changeset, :visit),
      "payload" => Ash.Changeset.get_argument(changeset, :payload)
    }

    data = Map.put(changeset.data.data, "resume", resume)
    Ash.Changeset.force_change_attribute(changeset, :data, data)
  end
end
