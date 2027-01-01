# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Fingerprint do
  @moduledoc """
  What each step of a workflow that asks a model sends it, as one fingerprint a step (#332): its
  settings (the prompt, the system text, the job, the shape of the answer, its tools), the model and the
  effort that answer it now, whichever of a job or its own setting names them, what each skill it
  names says, and the approved lessons in its reach. Two results are of the same work only when these
  are the same, so a result whose fingerprint is not today's is out of date.

  A delay, a retry or a name is in none. A note it may find is not either: which ones it finds follows
  from what it is asked.
  """

  alias MishkaAutomation.AI.Evals.Worst
  alias MishkaAutomation.Coding.Repositories
  alias MishkaAutomation.Evals.Comparison
  alias MishkaAutomation.Learning.LessonReach
  alias MishkaAutomation.{Shapes, Skills}

  @doc """
  The fingerprints of `steps` (`MishkaAutomation.AI.Evals.Worst.steps/2`) of `workflow`, by the step's id.
  One query when a step names a skill, one when a step reads lessons, and one when such a step works on a repository.
  """
  @spec of(Worst.steps(), map()) :: %{optional(String.t()) => String.t()}
  def of(steps, workflow) do
    skills = skills(steps, workflow.site_id)
    lessons = lessons(Enum.filter(steps, &lessons?/1), workflow)

    Map.new(steps, fn step ->
      {step.id,
       Comparison.key(%{
         settings: own(step.settings),
         answers: Enum.map(step.answers, &answer(&1, step.settings)),
         skills: Enum.map(named(step), &{&1, skills[&1]}),
         lessons: Map.get(lessons, step.id, [])
       })}
    end)
  end

  defp answer(answer, settings),
    do: {answer.model.model_id, answer.provider.slug, settings.effort || to_string(answer.effort)}

  # What a step asks for beside its words is said once, by what answers it: a job, a model's row and a
  # skill's version are not part of its settings here, so a step moved to a model by its job or by its
  # own setting sends the same.
  defp own(settings),
    do: settings |> Shapes.to_data() |> Map.drop(~w(job model_id candidates effort skills))

  defp skills(steps, site_id) do
    slugs = steps |> Enum.flat_map(&pinned/1) |> Enum.uniq()

    case Skills.tried(site_id, slugs) do
      {:ok, skills} -> Map.new(skills, &{&1.slug, rules(&1)})
      {:error, _missing} -> %{}
    end
  end

  # What is sent of it, not its number: a draft written over keeps the number.
  defp rules(%{off?: true}), do: :off

  defp rules(skill),
    do: Comparison.key(Map.take(skill, [:title, :description, :instructions, :files]))

  defp named(step),
    do: step |> pinned() |> Enum.map(&(&1 |> String.split("@") |> hd())) |> Enum.sort()

  defp pinned(%{settings: %{skills: skills}}) when is_list(skills), do: skills
  defp pinned(_step), do: []

  defp lessons?(%{settings: %{notes: %{lessons: false}}}), do: false
  defp lessons?(%{settings: %{lessons: on?}}), do: on? != false
  defp lessons?(%{settings: settings}), do: is_map_key(settings, :notes)

  # Which ones and in which order, as each step is given them: with no text, and as the system reads them.
  defp lessons(steps, workflow) do
    repositories = Repositories.keys(workflow.site_id, Enum.flat_map(steps, &named_repository/1))

    steps
    |> Enum.map(
      &%{
        site_id: workflow.site_id,
        project_id: workflow.project_id,
        workflow_id: workflow.id,
        step_id: &1.id,
        repository: repositories[&1 |> named_repository() |> List.first()]
      }
    )
    |> LessonReach.in_reach_of(authorize?: false)
    |> Enum.zip_with(steps, fn found, step ->
      {step.id, Enum.map(found.read, &{&1.note_id, &1.version})}
    end)
    |> Map.new()
  end

  defp named_repository(%{settings: %{repository: repository, connection: connection}})
       when is_binary(repository) and repository != "" and is_binary(connection),
       do: [{connection, repository}]

  defp named_repository(_none), do: []
end
