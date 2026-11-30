# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.WakeRun do
  @moduledoc """
  Once a `MishkaAutomation.Wait` ends, wakes its run (`MishkaAutomation.Run`'s `:wake`) with what
  the waiting step is handed: the person's answer as they gave it (`%{"answer" => "approved"}` to
  an approval, `%{"answer" => %{…the form…}}` to a question), `%{}` after a timer, `%{"timeout" => true}` when
  nobody answered in time, or nothing before the next attempt of a failed step. The run's `:wake`
  is the engine's own, so it is called with AshOban's private context. A run that is no longer
  waiting refuses to wake, and the wait's action then fails and rolls back.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, wait ->
      wait |> wake(context.actor) |> woken(wait)
    end)
  end

  defp wake(wait, actor) do
    opts = [actor: actor, tenant: wait.site_id, context: %{private: %{ash_oban?: true}}]
    resume = %{"step_id" => wait.step_id, "visit" => wait.visit, "payload" => payload(wait)}

    with {:ok, run} <- MishkaAutomation.get_run(wait.run_id, opts) do
      run
      |> Ash.Changeset.for_update(:wake, %{resume: resume}, opts)
      |> Ash.update()
    end
  end

  defp woken({:ok, _run}, wait), do: {:ok, wait}
  defp woken({:error, error}, _wait), do: {:error, error}

  defp payload(%{purpose: :retry}), do: nil
  defp payload(%{state: :answered, answer: answer}), do: answer
  defp payload(%{state: :expired, kind: :decision}), do: %{"timeout" => true}
  defp payload(%{state: :expired, kind: :timer}), do: %{}
end
