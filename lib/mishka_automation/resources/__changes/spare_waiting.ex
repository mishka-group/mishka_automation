# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SpareWaiting do
  @moduledoc """
  `MishkaAutomation.Run :spare_waiting`: a run that does not count time waiting for a person
  (`waiting_counts` false, from `automation.runs.count_waiting`) has its `deadline_at` moved by
  the seconds a person's card waited. A run with no limit, or one that counts waiting, is left as
  it is.

  ## Telemetry

    * `[:mishka_cms, :automation_run, :waiting_spared]` when a limit moved, with the measurement
      `:seconds` and the metadata `:run_id` and `:site_id`.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    run = changeset.data
    seconds = Ash.Changeset.get_argument(changeset, :seconds)

    case run do
      %{waiting_counts: false, deadline_at: %DateTime{} = deadline} when seconds > 0 ->
        changeset
        |> Ash.Changeset.force_change_attribute(
          :deadline_at,
          DateTime.add(deadline, seconds, :second)
        )
        |> Ash.Changeset.after_action(fn _changeset, run ->
          :telemetry.execute(
            [:mishka_cms, :automation_run, :waiting_spared],
            %{seconds: seconds},
            %{run_id: run.id, site_id: run.site_id}
          )

          {:ok, run}
        end)

      _counted ->
        changeset
    end
  end
end
