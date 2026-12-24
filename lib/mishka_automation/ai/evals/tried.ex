# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Tried do
  @moduledoc """
  A workflow's draft with what a person tries in it before they use it (#334): another model on its
  steps, or a skill at a version that is not live yet. `asked` is what a run was asked for:

    * `"model"`, a model's row id: every step with one model of its own answers on it, or only those of
      the job `"job"`. A step keeps the effort its job gives it, so only the model differs. A step that
      compares models keeps its own.
    * `"skills"`, `%{"blog-post" => 3}`: each step that names the skill reads that version of it
      (`MishkaAutomation.Skills.pinned/2`).

  The draft that comes back is one a person can save, so using a model is writing the draft its trial
  ran.
  """

  alias MishkaAutomation.AI.Models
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
      |> Map.update("effort", efforts[job(settings)], &(&1 || efforts[job(settings)]))
    end)
  end

  def put(draft, %{"skills" => %{} = versions}, _site_id) do
    changed(draft, &is_list((&1["settings"] || %{})["skills"]), fn settings ->
      Map.update!(settings, "skills", fn names ->
        Enum.map(names, &Skills.pinned(&1, versions[&1]))
      end)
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

  defp effort(_site_id, nil), do: nil

  defp effort(site_id, job) do
    case Models.for_job(site_id, job) do
      {:ok, %{effort: effort}} -> to_string(effort)
      {:error, _why} -> nil
    end
  end
end
