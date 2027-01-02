# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.LetBegin do
  @moduledoc """
  A person lets one start begin that a limit on words from outside holds (`MishkaAutomation.Run :let_begin`): it waits its turn
  as any start from now on, and begins at once when there is room (`MishkaAutomation.Guard.Held.release/1`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Expr

  alias Ash.Changeset
  alias MishkaAutomation.Guard.Held

  @impl true
  def change(%{data: %{state: :held, held_for: :guard}} = changeset, _opts, _context) do
    changeset
    |> Changeset.filter(Ash.Expr.expr(state == :held and held_for == :guard))
    |> Changeset.force_change_attributes(%{held_for: :per_minute, held_until: DateTime.utc_now()})
    |> Changeset.after_transaction(fn
      _changeset, {:ok, run} ->
        :ok = Held.release(run.site_id)
        {:ok, run}

      _changeset, refused ->
        refused
    end)
  end

  def change(changeset, _opts, _context),
    do:
      Changeset.add_error(changeset,
        field: :state,
        message: gettext("It does not wait for a person.")
      )
end
