# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.AddNotesAndLessons do
  @moduledoc """
  "Add notes and lessons" of a site's step pipeline (#314), on `"automation:step:before_run"`: a step
  whose settings turn `notes` on is handed the notes and the approved lessons
  `MishkaAutomation.Knowledge.StepNotes` reads as the run's person, in `notes.given` of its settings
  for this call, and its log says how many. A search refused stops the step with the search's
  sentence. Every other step passes untouched, with no query.

  A site switches it off in Settings, Step pipeline: from the next step on no step is given any.
  """

  use MishkaInstaller.Event.Hook, event: "automation:step:before_run", initial: %{priority: 50}

  alias MishkaAutomation.Knowledge.StepNotes

  @impl true
  def call(%{stop: nil} = data) do
    case StepNotes.read(data) do
      {:ok, given, line} ->
        new_data =
          data
          |> put_in([:step, "settings", "notes", "given"], given)
          |> Map.update!(:log, &(&1 ++ [line]))

        {:reply, new_data}

      {:error, sentence} ->
        {:reply, :halt, %{data | stop: sentence}}

      :none ->
        {:reply, data}
    end
  end

  def call(data), do: {:reply, data}

  @doc "A memory run loses nothing without it: no step that asks for notes runs in memory."
  @spec missed_in_memory?() :: false
  def missed_in_memory?, do: false
end
