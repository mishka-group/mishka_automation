# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Unarchive do
  @moduledoc """
  Brings an archived workflow back: paused when it has a version, a draft when not. One that was
  paused before it was archived keeps who paused it, when and why; any other is paused now, by
  the person who brings it back, and its reason says that it came back.

  The Undo of an archive (`MishkaAutomation.Workflow.PutBack`, the context's `as_before?`) brings
  back the state it had (`archived_from`), so one that was live is live again and its starts that
  waited begin.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.LetWaitingBegin

  @impl true
  def change(changeset, _opts, %{actor: actor} = context) do
    back = back(changeset.data, changeset.context[:as_before?])

    changeset
    |> AshStateMachine.transition_state(back)
    |> Changeset.force_change_attributes(%{
      archived_reason: nil,
      archived_at: nil,
      archived_by_id: nil,
      archived_from: nil
    })
    |> paused(back, actor)
    |> begins(back, context)
  end

  defp paused(%{data: %{paused_by_id: nil, paused_reason: nil}} = changeset, :paused, actor) do
    Changeset.force_change_attributes(changeset, %{
      paused_at: DateTime.utc_now(),
      paused_reason: plain("default", gettext_noop("It was brought back from the archive."), []),
      paused_by_id: actor && Map.get(actor, :id)
    })
  end

  defp paused(changeset, _back, _actor), do: changeset

  defp begins(changeset, :active, context), do: LetWaitingBegin.change(changeset, [], context)
  defp begins(changeset, _back, _context), do: changeset

  defp back(%{live_version_id: nil}, _as_before?), do: :draft
  defp back(%{archived_from: :active}, true), do: :active
  defp back(_workflow, _as_before?), do: :paused
end
