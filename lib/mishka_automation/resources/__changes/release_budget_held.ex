# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ReleaseBudgetHeld do
  @moduledoc """
  Lets the runs that wait for room go on once a budget or a provider's cap has changed
  (`MishkaAutomation.Resources.Actions.ReleaseBudgetHeld.soon/0`): one job, queued in the write's
  own transaction, so it reads what was written. With `changing:` only when that attribute changes.

      change Changes.ReleaseBudgetHeld
      change {Changes.ReleaseBudgetHeld, changing: :limits}
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Resources.Actions.ReleaseBudgetHeld

  @impl true
  def change(changeset, opts, _context) do
    case changing?(changeset, opts[:changing]) do
      true ->
        Ash.Changeset.after_action(changeset, fn _changeset, record ->
          :ok = ReleaseBudgetHeld.soon()
          {:ok, record}
        end)

      false ->
        changeset
    end
  end

  defp changing?(_changeset, nil), do: true
  defp changing?(changeset, name), do: Ash.Changeset.changing_attribute?(changeset, name)
end
