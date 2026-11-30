# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutError do
  @moduledoc "Keeps the short sentence of the error a run's job failed with (`MishkaAutomation.Engine.Errors`)."

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    message =
      changeset |> Ash.Changeset.get_argument(:error) |> MishkaAutomation.Engine.Errors.message()

    Ash.Changeset.force_change_attribute(changeset, :error, message)
  end
end
