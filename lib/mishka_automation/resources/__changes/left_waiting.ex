# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.LeftWaiting do
  @moduledoc """
  Why a run or a branch that waited for nothing fails (`:left_waiting`). It is not brought on with the
  answer of its last wait: that answer may have been used already, and a yes would count twice.

  ## Telemetry

  `[:mishka_cms, :automation_engine, :left_waiting]` once it is written, with `:site_id`, `:run_id` and
  `:branch_id` (nil for the run itself); measurement `:count` (`1`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  @impl true
  def change(changeset, _opts, _context) do
    said =
      gettext_noop(
        "It waited for something that had ended already, so nothing could bring it on. Run it again from the step it waited at"
      )

    changeset
    |> Ash.Changeset.force_change_attribute(:error, plain("default", said, []))
    |> Ash.Changeset.after_action(fn _changeset, left -> {:ok, told(left)} end)
  end

  defp told(left) do
    :telemetry.execute([:mishka_cms, :automation_engine, :left_waiting], %{count: 1}, %{
      site_id: left.site_id,
      run_id: Map.get(left, :run_id, left.id),
      branch_id: if(is_map_key(left, :run_id), do: left.id)
    })

    left
  end
end
