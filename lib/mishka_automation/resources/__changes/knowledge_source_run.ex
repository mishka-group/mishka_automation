# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeSourceRun do
  @moduledoc """
  The job of `MishkaAutomation.KnowledgeSource :run`: runs the source once
  (`MishkaAutomation.Knowledge.Sources.run/2`) outside a transaction, as the person who added it,
  whom the run loads itself, since a scheduled job has no actor. The action's own write changes
  nothing. With `failed: true` (`:fail`, after three errors) it writes the sentence and the next
  time instead.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Knowledge.Sources

  @impl true
  def change(changeset, opts, _context) do
    case Keyword.get(opts, :failed, false) do
      true ->
        Ash.Changeset.change_attributes(changeset, Sources.failed_changes(changeset.data))

      false ->
        Ash.Changeset.before_action(changeset, fn changeset ->
          %{changeset | data: Sources.run(changeset.data)}
        end)
    end
  end
end
