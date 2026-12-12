# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Unarchive do
  @moduledoc "Brings an archived workflow back: paused when it has a version, a draft when not."

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> AshStateMachine.transition_state(back(changeset.data.live_version_id))
    |> Changeset.force_change_attributes(%{
      archived_reason: nil,
      archived_at: nil,
      archived_by_id: nil
    })
  end

  defp back(nil), do: :draft
  defp back(_live_version_id), do: :paused
end
