# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.EnqueueBranch do
  @moduledoc """
  Queues a branch's `:advance` job (`AshOban.run_trigger/3`, queue `automation_branches`) once
  the action that made it ready has written it, in the same transaction. AshOban keeps one job per
  branch; `successor: true` as `MishkaAutomation.Resources.Changes.EnqueueAdvance`.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, branch ->
      enqueue([branch], context.actor, opts)
      {:ok, branch}
    end)
  end

  @doc "Queues the `:advance` job of each branch; `successor: true` as `EnqueueAdvance.enqueue/3`."
  @spec enqueue([MishkaAutomation.Branch.t()], term(), keyword()) :: :ok
  def enqueue(branches, actor, opts \\ [])
  def enqueue([], _actor, _opts), do: :ok

  def enqueue([first | _] = branches, actor, opts) do
    AshOban.run_triggers(
      branches,
      :advance,
      [actor: actor, tenant: first.site_id] ++
        MishkaAutomation.Resources.Changes.EnqueueAdvance.unique(opts)
    )

    :ok
  end
end
