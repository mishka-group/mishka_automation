# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.WriteMemory do
  @moduledoc """
  "Write memory" of a site's step pipeline (#314), on `"automation:step:after_run"`: the answer of a step
  whose settings turn `keep` on is kept as a note of the run or the workflow, once, through the
  same effect as Keep a note (`MishkaAutomation.Knowledge.StepNotes.keep/1`). When it cannot be kept
  the step's log says why, and when the note waits for a person it says that. Every other step passes untouched, with no query.

  A site switches it off in Settings, Step pipeline: from the next step on no answer is kept.
  """

  use MishkaInstaller.Event.Hook, event: "automation:step:after_run", initial: %{priority: 50}

  alias MishkaAutomation.Knowledge.StepNotes

  @impl true
  def call(data) do
    case StepNotes.keep(data) do
      {:ok, effect, lines} ->
        {:reply, data |> Map.update!(:effects, &(&1 ++ [effect])) |> logged(lines)}

      {:said, line} ->
        {:reply, logged(data, [line])}

      :none ->
        {:reply, data}
    end
  end

  defp logged(data, lines), do: Map.update!(data, :log, &(&1 ++ lines))

  @doc "A memory run loses nothing without it: no step that keeps its answer runs in memory."
  @spec missed_in_memory?() :: false
  def missed_in_memory?, do: false
end
