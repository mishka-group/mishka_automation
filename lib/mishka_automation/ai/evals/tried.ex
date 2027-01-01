# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Tried do
  @moduledoc """
  A workflow's draft with what a person tries in it before they use it (#334): another model on its
  steps, a skill at a version that is not live yet, or a lesson nobody approved yet. `asked` is what a run was asked for:

    * `"model"`, a model's row id: every step with one model of its own answers on it, or only those of
      the job `"job"`. A step keeps the effort its job gives it, so only the model differs. A step that
      compares models keeps its own.
    * `"skills"`, `%{"blog-post" => 3}`: each step that names the skill reads that version of it
      (`MishkaAutomation.Skills.pinned/2`).
    * `"lesson"`, one as a step is given it (`MishkaAutomation.Knowledge.StepNotes`): each step
      that reads lessons before it asks a model reads this one too, before the approved ones in its reach.
    * `"fallbacks"`, `true`: each step that names a job answers on the model that job falls back to, as it
      would once the job's own model refuses. A job with no fallback stays as it is.

  The draft that comes back is one a person can save, so using a model is writing the draft its trial
  ran.
  """

  alias MishkaAutomation.AI.Models
  alias MishkaAutomation.Knowledge.StepNotes
  alias MishkaAutomation.{Plugins, Skills}

  @doc "`draft` with what `asked` tries, on `site_id`. One read a job when a model is tried."
  @spec put(map(), map(), String.t()) :: map()
  def put(draft, %{"model" => id} = asked, site_id) when is_binary(id) do
    types = one_model()
    job = asked["job"]
    mine = &(&1["type"] in types and of_job?(&1["settings"] || %{}, job))

    efforts =
      for step <- draft["steps"] || [], mine.(step), uniq: true, do: job(step["settings"] || %{})

    efforts = Map.new(efforts, &{&1, effort(site_id, &1)})

    changed(draft, mine, fn settings ->
      settings
      |> Map.put("model_id", id)
      |> Map.delete("fallback_id")
      |> Map.update("effort", efforts[job(settings)], &(&1 || efforts[job(settings)]))
    end)
  end

  def put(draft, %{"fallbacks" => true}, site_id) do
    types = one_model()
    named = &if(&1["type"] in types, do: job(&1["settings"] || %{}))

    fallbacks =
      for step <- draft["steps"] || [], job = named.(step), uniq: true, do: job

    fallbacks = Map.new(fallbacks, &{&1, fallback(site_id, &1)})

    changed(draft, &(fallbacks[named.(&1)] != nil), fn settings ->
      {id, effort} = fallbacks[job(settings)]
      settings |> Map.put("model_id", id) |> Map.update("effort", effort, &(&1 || effort))
    end)
  end

  def put(draft, %{"skills" => %{} = versions}, _site_id) do
    changed(draft, &is_list((&1["settings"] || %{})["skills"]), fn settings ->
      Map.update!(settings, "skills", fn names ->
        Enum.map(names, &Skills.pinned(&1, versions[&1]))
      end)
    end)
  end

  def put(draft, %{"lesson" => %{} = lesson}, _site_id) do
    changed(draft, &StepNotes.given_lessons?/1, fn settings ->
      notes = settings["notes"] || %{}
      given = Map.put(notes["given"] || %{}, "lessons", [lesson])
      Map.put(settings, "notes", Map.put(notes, "given", given))
    end)
  end

  def put(draft, _nothing, _site_id), do: draft

  defp changed(draft, mine?, change) do
    set =
      &if(mine?.(&1), do: Map.put(&1, "settings", change.(&1["settings"] || %{})), else: &1)

    Map.update(draft, "steps", [], &Enum.map(&1, set))
  end

  # The step types whose settings name one job or one model.
  defp one_model do
    for module <- Plugins.all(:step_types),
        values = Plugins.values(module),
        values.kind in [:ai, :agent] and values.settings != nil,
        values.settings |> struct() |> Map.has_key?(:model_id),
        do: values.key
  end

  defp of_job?(_settings, nil), do: true
  defp of_job?(settings, job), do: is_nil(settings["model_id"]) and job(settings) == job

  defp job(%{"model_id" => id}) when is_binary(id), do: nil
  defp job(settings), do: settings["job"] || "default"

  defp fallback(site_id, job) do
    case Models.for_job(site_id, job) do
      {:ok, %{fallback: %{id: id}, effort: effort}} -> {id, to_string(effort)}
      _none -> nil
    end
  end

  defp effort(_site_id, nil), do: nil

  defp effort(site_id, job) do
    case Models.for_job(site_id, job) do
      {:ok, %{effort: effort}} -> to_string(effort)
      {:error, _why} -> nil
    end
  end
end
