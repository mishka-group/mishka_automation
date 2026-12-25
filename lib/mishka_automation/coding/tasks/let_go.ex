# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.LetGo do
  @moduledoc """
  Takes a coding task out of the hands of its machine, and closes the requests its agent still had
  open and the checks that still run, since nobody waits for their answers any more:

    * with no option the task is ready again, from its first stage, for any machine, or for the one its
      step named (`only_machine_id`);
    * `to: :stopped`: it is over. It keeps its machine, so that agent hears why at its next call;
    * `to: :handed`: its agent handed it in. With no repository there is nothing to check, so it is done;
      any other goes on in its stage;
    * `to: :failed`: its last round did not fit. It keeps its machine, as a stopped one does;
    * `to: :before`: a stop is undone. It goes on where it was; what waited for an answer works on, and
      its agent asks again.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Coding.Checks
  alias MishkaAutomation.Coding.Tasks.{Ask, Stage}
  alias MishkaAutomation.CodingMessage

  @clear %{
    ended_at: nil,
    stopped_why: nil,
    stopped_by_id: nil,
    stopped_from: nil,
    taken_over: false
  }

  @impl true
  def change(changeset, opts, context) do
    changeset
    |> Changeset.force_change_attributes(moved(opts[:to], changeset, context.actor))
    |> Changeset.after_action(fn _changeset, task ->
      close(task)
      if opts[:to] != :handed, do: Checks.close(task)
      {:ok, task}
    end)
  end

  defp moved(nil, changeset, _actor),
    do:
      Map.merge(@clear, %{
        state: :ready,
        stage: :reproduce,
        machine_id: Changeset.get_attribute(changeset, :only_machine_id),
        claimed_at: nil
      })

  defp moved(to, %Changeset{data: task}, actor), do: moved(to, task, actor)

  defp moved(:stopped, task, actor),
    do: %{
      state: :stopped,
      stopped_from: task.state,
      stopped_by_id: actor && actor.id,
      ended_at: DateTime.utc_now()
    }

  defp moved(:failed, _task, _actor), do: %{state: :failed, ended_at: DateTime.utc_now()}

  defp moved(:handed, %{repository: nil}, _actor),
    do: %{state: :done, ended_at: DateTime.utc_now()}

  defp moved(:handed, task, _actor), do: %{state: Stage.state(task.stage)}

  # The checks it waited for were closed with it, so its agent hands in again.
  defp moved(:before, %{stopped_from: :checking, stage: :checks}, _actor),
    do: Map.merge(@clear, %{state: :writing, stage: :fix, last_call_at: DateTime.utc_now()})

  # A task that had failed is over all the same.
  defp moved(:before, %{stopped_from: :failed} = task, _actor),
    do: Map.merge(@clear, %{state: :failed, ended_at: task.ended_at})

  defp moved(:before, %{stopped_from: from} = task, _actor),
    do:
      Map.merge(@clear, %{
        state: if(from == :waiting, do: Stage.state(task.stage), else: from || :ready),
        last_call_at: DateTime.utc_now()
      })

  defp close(task) do
    CodingMessage
    |> Ash.Query.filter(task_id == ^task.id and from == :agent and is_nil(read_at))
    |> Ash.read!(tenant: task.site_id, authorize?: false)
    |> Enum.each(&Ask.close/1)
  end
end
