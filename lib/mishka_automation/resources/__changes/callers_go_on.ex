# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.CallersGoOn do
  @moduledoc """
  A workflow that started nothing is live now, so what waited for it in the workflows that run it goes on
  (`MishkaAutomation.WaitReason.Workflow`): one job, once that is committed. None for a workflow that was
  live before, as each later publish finds it.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.WaitReason

  @impl true
  def change(%{data: %{state: :active}} = changeset, _opts, _context), do: changeset

  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, workflow ->
      if workflow.state == :active, do: :ok = WaitReason.changed()
      {:ok, workflow}
    end)
  end
end
