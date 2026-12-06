# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutTriggerStart do
  @moduledoc """
  A run a trigger starts (`MishkaAutomation.Resources.Actions.Fire`) says what started it: the trigger's
  type's `started_by` and the trigger's title, which `MishkaAutomation.start_run` is handed in its
  `automation_trigger` context. It runs after the action's own changes, so it wins over `:start`'s
  "a person", and before the checks before a start, which then treat it as a trigger's start
  ("already running" holds for it).
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, _context) do
    case changeset.context[:automation_trigger] do
      %{started_by: kind, label: label} when is_atom(kind) ->
        Changeset.force_change_attributes(changeset, %{
          started_by_kind: kind,
          started_by_label: label && String.slice(label, 0, 120)
        })

      _by_hand ->
        changeset
    end
  end
end
