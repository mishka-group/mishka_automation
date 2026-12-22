# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.TellAgain do
  @moduledoc """
  A budget whose cap, or what happens there, is changed is told of again when it is held
  (`held_told_for`), one whose cap or warning line is changed when it is near it
  (`near_told_for`); any other change of it tells nobody anything twice. The marks are cleared in
  the row whatever they were when the record was read, since the budget gate may have written them
  while a form was open.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @marks [held_told_for: [:cap, :at_limit], near_told_for: [:cap, :warn_at]]

  @impl true
  def change(changeset, _opts, _context) do
    for {mark, fields} <- @marks,
        Enum.any?(fields, &Changeset.changing_attribute?(changeset, &1)),
        reduce: changeset do
      changeset -> Changeset.atomic_update(changeset, mark, nil)
    end
  end
end
