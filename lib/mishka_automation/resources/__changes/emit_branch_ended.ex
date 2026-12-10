# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.EmitBranchEnded do
  @moduledoc """
  Emits `:branch_ended` (`MishkaAutomation.Engine.Signals`) once a `MishkaAutomation.Branch` has ended,
  with how many of its items succeeded and failed, and whether a person refused it (`refused`): one item for a branch, each entry of its
  `output["items"]` for a chunk of a for-each. Its gate counts them in this transaction.

  ## Telemetry

  `[:mishka_cms, :automation_branch, :ended]` once the signal is delivered, with `:site_id`,
  `:run_id`, `:gate_id`, `:branch_id` and `:state`; measurements `:ok`, `:refused` and `:failed`.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Engine.Signals

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, branch ->
      {ok, failed} = counts(branch)
      refused = refused(branch)

      with :ok <-
             Ash.Signals.emit(changeset, Signals, :branch_ended, %{
               gate_id: branch.gate_id,
               ok: ok,
               refused: refused,
               failed: failed
             }) do
        :telemetry.execute(
          [:mishka_cms, :automation_branch, :ended],
          %{ok: ok, refused: refused, failed: failed},
          %{
            site_id: branch.site_id,
            run_id: branch.run_id,
            gate_id: branch.gate_id,
            branch_id: branch.id,
            state: branch.state
          }
        )

        {:ok, branch}
      end
    end)
  end

  @doc "How many items of `branch` succeeded and failed."
  @spec counts(map()) :: {non_neg_integer(), non_neg_integer()}
  def counts(%{chunk: true, output: %{"items" => items}}) when is_list(items) do
    failed = Enum.count(items, &(&1["status"] == "failed"))
    {length(items) - failed, failed}
  end

  def counts(%{state: :succeeded}), do: {1, 0}
  def counts(%{state: :failed}), do: {0, 1}

  defp refused(%{state: :succeeded, refused: true}), do: 1
  defp refused(_branch), do: 0
end
