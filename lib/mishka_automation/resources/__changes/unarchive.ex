# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Unarchive do
  @moduledoc """
  Brings an archived workflow back: paused when it has a version, a draft when not. One that was
  paused before it was archived keeps who paused it, when and why; any other is paused now, by
  the person who brings it back.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    back = back(changeset.data.live_version_id)

    changeset
    |> AshStateMachine.transition_state(back)
    |> Changeset.force_change_attributes(%{
      archived_reason: nil,
      archived_at: nil,
      archived_by_id: nil
    })
    |> paused(back, actor)
  end

  defp paused(%{data: %{paused_by_id: nil, paused_reason: nil}} = changeset, :paused, actor) do
    Changeset.force_change_attributes(changeset, %{
      paused_at: DateTime.utc_now(),
      paused_by_id: actor && Map.get(actor, :id)
    })
  end

  defp paused(changeset, _back, _actor), do: changeset

  defp back(nil), do: :draft
  defp back(_live_version_id), do: :paused
end
