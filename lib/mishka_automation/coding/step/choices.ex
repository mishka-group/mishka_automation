# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Step.Choices do
  @moduledoc """
  What the start of a run may choose for its Coding agent step: the agent, one machine, the fix rounds and
  the most it may cost. The window "New task" sends them as the value `how` of the run it starts
  (`MishkaAutomation.Coding.Tasks.TaskForm`), and the step reads them through its setting `choices`.

  What is not chosen stays as the step says. A name this does not know is refused, so a start cannot set
  anything else of the task.
  """
  use GuardedStruct

  use Gettext, backend: MishkaCmsCore.Gettext

  guardedstruct authorized_fields: true do
    field :agent, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=80])"
    field :machine_id, String.t(), derives: "validate(optional=[uuid])"
    field :rounds, integer(), derives: "validate(optional=[integer, min_len=0, max_len=5])"

    field :budget, String.t(),
      derives: "validate(optional=[string, regex=^[0-9]{1,2}(\\.[0-9]{1,4})?$])",
      doc: "US dollars, written as a number."
  end

  @doc """
  The choices in `given`, by name, without those nobody made; `{:error, sentence}` when they are no
  choices of a task.

      iex> MishkaAutomation.Coding.Step.Choices.read(%{"agent" => "codex", "rounds" => 1, "budget" => nil})
      {:ok, %{agent: "codex", rounds: 1}}
      iex> MishkaAutomation.Coding.Step.Choices.read("")
      {:ok, %{}}
  """
  @spec read(term()) :: {:ok, map()} | {:error, String.t()}
  def read(none) when none in [nil, ""], do: {:ok, %{}}

  def read(%{} = given) do
    case builder(given) do
      {:ok, choices} ->
        {:ok,
         choices |> Map.from_struct() |> Map.reject(fn {_name, value} -> value in [nil, ""] end)}

      {:error, _errors} ->
        refused()
    end
  end

  def read(_other), do: refused()

  defp refused,
    do: {:error, gettext("What the start chose for the coding agent does not fit a task.")}
end
