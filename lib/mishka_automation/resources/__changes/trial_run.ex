# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.TrialRun do
  @moduledoc """
  The time a trial of an eval suite may take (`MishkaAutomation.Run :try_example`): its `seconds`,
  or what is left of the workflow's own limit when that is shorter.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, _context) do
    Changeset.before_action(changeset, fn changeset ->
      seconds = Changeset.get_argument(changeset, :seconds)
      until = DateTime.add(DateTime.utc_now(), seconds, :second)

      Changeset.force_change_attribute(
        changeset,
        :deadline_at,
        sooner(Changeset.get_attribute(changeset, :deadline_at), until)
      )
    end)
  end

  defp sooner(nil, until), do: until
  defp sooner(own, until), do: Enum.min([own, until], DateTime)
end
