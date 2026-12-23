# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.PutBack do
  @moduledoc """
  The Undo of an archive: the workflow is as it was before, a draft, paused, or live again. "Restore"
  on the Archived list is another thing, a workflow taken up after a while, and leaves it paused.

  It is the workflow's `:unarchive` as the person who undoes, so only who may publish brings one
  back. `put_back/2` does it for one workflow; a bulk work (`MishkaAutomation.Bulk.Walk`) does
  `as_before/2` in the transaction of its row.
  """

  alias MishkaAutomation.{Scope, Workflow}
  alias MishkaAutomation.Workflow.States

  @doc "Brings the archived `workflow` back to the state it had, as `person`."
  @spec as_before(Workflow.t(), map()) :: {:ok, Workflow.t()} | {:error, term()}
  def as_before(workflow, person),
    do: Scope.update(workflow, :unarchive, %{}, person, context: %{as_before?: true})

  @doc "Whether `workflow` was live when it was archived."
  @spec was_live?(Workflow.t()) :: boolean()
  def was_live?(%{archived_from: from}), do: from == :active

  @doc """
  Brings the archived `workflow` back to the state it had, as `person`. One that was live and can't
  be again is back all the same, paused: `{:paused, workflow, why}`.
  """
  @spec put_back(Workflow.t(), map()) ::
          {:ok, Workflow.t()} | {:paused, Workflow.t(), String.t()} | {:error, term()}
  def put_back(workflow, person) do
    case {as_before(workflow, person), was_live?(workflow)} do
      {{:error, error}, true} -> paused(workflow, person, States.message(error))
      {answer, _live?} -> answer
    end
  end

  defp paused(workflow, person, why) do
    with {:ok, back} <- Scope.update(workflow, :unarchive, person), do: {:paused, back, why}
  end
end
