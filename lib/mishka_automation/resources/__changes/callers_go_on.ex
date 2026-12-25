# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.CallersGoOn do
  @moduledoc """
  A workflow that started nothing is live now, so what waited for it in the workflows that run it goes on
  (`MishkaAutomation.WaitReason.Workflow`): one job, once that is committed, when a workflow of its site
  waits for it (`MishkaAutomation.Engine.Needs.Waiters.any?/2`, one read). A workflow that was live before,
  as each later publish finds it, reads nothing.

  One that begins to wait at the same moment is not missed: it looks again after it noted its wait
  (`MishkaAutomation.Engine.Needs.look_again/0`).
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Engine.Needs.Waiters
  alias MishkaAutomation.WaitReason

  @impl true
  def change(%{data: %{state: :active}} = changeset, _opts, _context), do: changeset

  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, workflow ->
      if waited_for?(workflow), do: :ok = WaitReason.changed()
      {:ok, workflow}
    end)
  end

  defp waited_for?(%{state: :active} = workflow),
    do: Waiters.any?("workflow:" <> workflow.id, workflow.site_id)

  defp waited_for?(_not_live), do: false
end
