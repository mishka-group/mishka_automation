# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.CountWaiting do
  @moduledoc """
  `MishkaAutomation.Wait :count_waiting`: writes on a card how many things wait for its one answer by
  now, under `"waiting"` of its decision (`MishkaAutomation.Decisions.Card.since/1`). What it asks stays
  as it was, so a person who reads it may answer all the same
  (`MishkaAutomationWeb.Decisions.Press.version/1`).
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, _context),
    do: Changeset.before_action(changeset, &written(&1, &1.data.decision || %{}))

  defp written(changeset, decision) do
    now = Map.put(decision, "waiting", Changeset.get_argument(changeset, :waiting))
    Changeset.force_change_attribute(changeset, :decision, now)
  end
end
