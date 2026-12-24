# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Fingerprint do
  @moduledoc """
  What each step of a workflow that asks a model sends it, as one fingerprint a step (#332): its
  settings (the prompt, the system text, the job, the shape of the answer, its tools), the model and the
  effort that answer it now, the version of each skill it names, and, for a step that reads notes, the
  lessons in its reach. Two results are of the same work only when these are the same, so a result
  whose fingerprint is not today's is out of date.

  A delay, a retry or a name is in none. A note it may find is not either: which ones it finds follows
  from what it is asked.
  """

  alias MishkaAutomation.AI.Evals.Worst
  alias MishkaAutomation.Evals.Comparison
  alias MishkaAutomation.Knowledge.StepNotes
  alias MishkaAutomation.{Shapes, Skills}

  @doc """
  The fingerprints of `steps` (`MishkaAutomation.AI.Evals.Worst.steps/2`) of `workflow`, by the step's id.
  One query when a step names a skill, one when a step reads notes.
  """
  @spec of(Worst.steps(), map()) :: %{optional(String.t()) => String.t()}
  def of(steps, workflow) do
    skills = skills(steps, workflow.site_id)
    lessons = if(Enum.any?(steps, &notes?/1), do: StepNotes.lessons_in_reach(workflow), else: [])

    Map.new(steps, fn step ->
      {step.id,
       Comparison.key(%{
         settings: Shapes.to_data(step.settings),
         model: step.answer.model.model_id,
         provider: step.answer.provider.slug,
         effort: step.answer.effort,
         skills: Enum.map(named(step), &{&1, skills[&1]}),
         lessons: if(notes?(step), do: lessons, else: [])
       })}
    end)
  end

  defp skills(steps, site_id) do
    slugs = steps |> Enum.flat_map(&named/1) |> Enum.uniq()

    case Skills.live(site_id, slugs) do
      {:ok, skills} -> Map.new(skills, &{&1.slug, {&1.version, &1.off?}})
      {:error, _missing} -> %{}
    end
  end

  defp named(%{settings: %{skills: skills}}) when is_list(skills), do: Enum.sort(skills)
  defp named(_step), do: []

  defp notes?(%{settings: %{notes: %{on: true}}}), do: true
  defp notes?(_step), do: false
end
