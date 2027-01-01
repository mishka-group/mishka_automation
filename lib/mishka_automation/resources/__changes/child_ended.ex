# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ChildEnded do
  @moduledoc """
  `MishkaAutomation.Wait :child_ended`: the run a "Run another workflow" step waits for
  (`child_run_id`, `MishkaAutomation.StepType.Subflow`) has ended, so the wait's answer is how:

      %{"child" => %{"run_id" => …, "workflow_id" => …, "state" => "succeeded", "error" => nil,
                     "steps" => %{"<step id>" => %{"outcome" => …, "output" => …}}}}

  `state` is `succeeded`, `failed` or `cancelled`, `error` the run's own sentence when it failed,
  and `steps` the steps it ran as its own steps read them. Beside `child`, `touched` holds the marks of words
  from outside that run read (`MishkaAutomation.Guard.Words`), when it read any. One read of that run, by its id.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Guard.Words

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      wait = changeset.data

      case Ash.get(MishkaAutomation.Run, wait.child_run_id,
             action: :engine_read,
             tenant: wait.site_id,
             authorize?: false
           ) do
        {:ok, child} ->
          answer = Words.beside(%{"child" => answer(child)}, Words.everything(child.data || %{}))
          Ash.Changeset.force_change_attribute(changeset, :answer, answer)

        {:error, _gone} ->
          Ash.Changeset.add_error(changeset, field: :child_run_id, message: "is gone")
      end
    end)
  end

  @doc "How the run `child` ended, as the waiting step is handed it."
  @spec answer(map()) :: map()
  def answer(child),
    do: %{
      "run_id" => child.id,
      "workflow_id" => child.workflow_id,
      "state" => to_string(child.state),
      "error" => child.error,
      "steps" => (child.data || %{})["steps"] || %{}
    }
end
