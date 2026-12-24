# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.OffPack do
  @moduledoc """
  Switches a `MishkaAutomation.CheckPack` off, with why and since when (`off: true`), or on again:
  written whatever the page last read of the pack.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, opts, _context) do
    case opts[:off] do
      true ->
        Changeset.atomic_update(changeset, %{
          off_at: DateTime.utc_now(),
          off_reason: Changeset.get_argument(changeset, :reason)
        })

      _on ->
        Changeset.atomic_update(changeset, %{off_at: nil, off_reason: nil})
    end
  end
end
