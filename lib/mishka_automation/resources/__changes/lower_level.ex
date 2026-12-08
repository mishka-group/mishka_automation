# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.LowerLevel do
  @moduledoc """
  Lowers a workflow's autonomy level to `:level`, never raising it: a workflow already at or under
  that level stays as it is. The draft's own level follows, so the next publish keeps it, and a
  raise that was running ends (`level_until`). Raising a level needs its evidence
  (`MishkaAutomation.Resources.Changes.RaiseLevel`), never here.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Draft

  @impl true
  def change(changeset, _opts, _context) do
    level = min(changeset.data.level, Changeset.get_argument(changeset, :level))
    draft = put_in(changeset.data.draft, [Access.key("limits", %{}), "level"], level)

    changeset
    |> Draft.put(draft)
    |> Changeset.force_change_attributes(%{
      level: level,
      level_reason: Changeset.get_argument(changeset, :reason),
      level_until: nil
    })
  end
end
