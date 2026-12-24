# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Outside do
  @moduledoc """
  The answer from outside to a step that waits for it: a coding agent on a person's machine, a
  service that calls back later (ADR 0063). A step type of any extension asks for such a wait
  (`MishkaAutomation.StepType`):

      {:ok, %{wait: %{outside: %{key: task.id, for: "a coding agent", until: until}}}}

  and whoever holds the answer ends it:

      Outside.done(site_id, task.id)

  The step is then called again with what `done/3` was given as its `:resume`, `%{}` when nothing,
  or with `%{"timeout" => true}` when `until` came first. The answer itself is best kept in a row of
  the extension's own, which the step reads when it is called again.

    * A wait always has an end. A step that gives none fails at once.
    * `done/3` works once: a second answer, one that comes late and one for another site find no
      open wait and change nothing. Of two in the same moment the database takes one.
    * The time it waits does not count against its run's time limit, only against its group's own.
    * The page of its run says who has the work and opens it, when the step type tells it
      (`c:MishkaAutomation.StepType.outside_told/2`).
    * When its run is stopped, or its branch is not needed any more, the step type hears it
      (`c:MishkaAutomation.StepType.outside_closed/2`), so what works outside can stop.
  """

  require Ash.Query

  alias MishkaAutomation.Wait

  @doc """
  Ends the open wait `key` of a site with `answer`, and its run goes on. `:none` when no wait is open
  under this key: it ended, or the step has not begun to wait yet. `:busy` when the run has not
  written yet that it waits: ask again in a moment.
  """
  @spec done(String.t(), String.t(), map()) :: :ok | :busy | :none
  def done(site_id, key, answer \\ %{}) do
    with %Wait{} = wait <- open(site_id, key),
         {:error, _refused} <- ended(wait, answer) do
      if open(site_id, key), do: :busy, else: :none
    else
      nil -> :none
      {:ok, _ended} -> :ok
    end
  end

  defp open(site_id, key) do
    Wait
    |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, authorize?: false)
    |> Ash.Query.filter(purpose == :outside and state == :open and outside_key == ^key)
    |> Ash.read_one!()
  end

  defp ended(wait, answer) do
    wait
    |> Ash.Changeset.for_update(:outside_done, %{answer: answer},
      tenant: wait.site_id,
      authorize?: false
    )
    |> Ash.update()
  end
end
