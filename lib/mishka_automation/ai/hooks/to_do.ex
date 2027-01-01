# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.ToDo do
  @moduledoc """
  Adds "Its AI steps have a model" to what a workflow needs before it is published
  (`MishkaAutomation.Workflow.ToDo`), on `"automation:workflow:to_do"`: open while a run would stop
  at a step no model answers (`MishkaAutomation.AI.Unanswered`), with the job or the provider that
  is missing and a button to Settings, Models and providers. In the editor's Audit each such step
  is the finding `ai_no_key`, a warning that holds the publish: a try in the sandbox asks no model,
  so it still goes.

  A skill kept for other workflows ("Who may use it", `MishkaAutomation.Skills.Access`) that a step
  newly names holds the publish the same way, as "Its skills may be used here" (`ai_skill_kept`),
  which is listed only then. One its live version names already is only said in the Audit. A skill the
  site does not have, or that has no live version, holds it too, as "Its skills are in the Library"
  (`skill_missing`): the step would fail. Both are asked of every step that takes skills, a coding agent's too.

  So does a model that failed Safety (`MishkaAutomation.Evals.Safety.held/2`), as "Its models passed
  Safety" (`model_unsafe`), listed only while a step asks one: with why, on each such step, and where
  another is picked, the step or the job. The second model of a job that is left out holds nothing, so it is
  no item: the Audit says it (`MishkaAutomationWeb.AI.StepAudit`).

  A draft with no AI step and no skill has no such item and reads nothing; one with AI steps takes at most
  five queries, one more when a step names a skill, two more when a model of a job failed Safety, and the
  workflow with its live version when a skill is kept for some workflows.
  A list asked with no site (a workflow not saved yet) is left as it is.
  """
  use MishkaInstaller.Event.Hook, event: "automation:workflow:to_do", initial: %{priority: 20}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.Unanswered
  alias MishkaAutomation.Evals.Safety
  alias MishkaAutomation.Resources.Changes.Draft
  alias MishkaAutomation.Skills
  alias MishkaAutomation.Skills.Access
  alias MishkaAutomationWeb.Routes

  @impl true
  def call(%{workflow: %{site_id: site_id, draft: draft} = workflow, items: items} = data)
      when is_binary(site_id) and is_list(items) do
    steps = (draft || %{}) |> Draft.get(["steps"]) |> List.wrap()

    asked =
      if Enum.any?(steps, &Unanswered.ai?/1),
        do: [item(Unanswered.steps(steps, site_id))],
        else: []

    asked = asked ++ skills(steps, workflow)
    {:reply, %{data | items: items ++ asked ++ unsafe(Safety.held(steps, site_id))}}
  end

  def call(data), do: {:reply, data}

  defp item(found) do
    stopping = Enum.filter(found, & &1.stops?)

    %{
      key: "models",
      label: gettext_noop("Its AI steps have a model"),
      done: stopping == [],
      detail: stopping |> Enum.map(& &1.why) |> Enum.uniq() |> Enum.join(" "),
      action: "go",
      href: Routes.settings_path("models"),
      verb: gettext_noop("Open Settings"),
      rule: "ai_no_key",
      group: gettext_noop("Steps"),
      level: "warning",
      places: Enum.map(stopping, &place/1)
    }
  end

  defp unsafe([]), do: []

  defp unsafe(held) do
    %{
      key: "safety",
      label: gettext_noop("Its models passed Safety"),
      done: false,
      detail: held |> Enum.map(&"#{&1.why} #{&1.mend}") |> Enum.uniq() |> Enum.join(" "),
      see_href: Routes.eval_suite_path("safety", "models"),
      see_verb: gettext_noop("Open Safety"),
      rule: "model_unsafe",
      group: gettext_noop("Steps"),
      level: "warning",
      places: Enum.map(held, &unsafe_place/1)
    }
    |> Map.merge(unsafe_way(held))
    |> List.wrap()
  end

  # A model a step names itself is changed on the step.
  defp unsafe_way(held) do
    case Enum.any?(held, & &1.job) do
      true ->
        %{action: "go", href: Routes.settings_path("models"), verb: gettext_noop("Open Settings")}

      false ->
        %{action: "builder"}
    end
  end

  defp unsafe_place(held) do
    %{
      node: held.step,
      field: "model",
      message: held.title,
      detail: held.why,
      suggestion: held.mend
    }
  end

  defp skills(steps, workflow) do
    %{shut: shut, missing: missing} =
      Access.judged(steps, Map.get(workflow, :id), workflow.site_id, nil)

    missing_item(missing) ++ shut_item(Enum.reject(shut, & &1.live?))
  end

  defp missing_item([]), do: []

  defp missing_item(missing) do
    [
      %{
        key: "skills_missing",
        label: gettext_noop("Its skills are in the Library"),
        done: false,
        detail: missing |> Enum.map(&missing_words/1) |> Enum.uniq() |> Enum.join(" "),
        rule: "skill_missing",
        group: gettext_noop("Steps"),
        level: "warning",
        places: Enum.map(missing, &missing_place/1)
      }
    ]
  end

  defp missing_words(%{slug: slug}), do: Skills.no_version(slug)

  defp missing_place(missing) do
    %{
      node: missing.step,
      field: "skills",
      message: missing_words(missing),
      detail: gettext("The step fails in every run while it names it."),
      suggestion:
        gettext("Take the skill off the step, or make a version of it live in the Library.")
    }
  end

  defp shut_item([]), do: []

  defp shut_item(shut) do
    [
      %{
        key: "skills",
        label: gettext_noop("Its skills may be used here"),
        done: false,
        detail: shut |> Enum.map(&kept_words/1) |> Enum.uniq() |> Enum.join(" "),
        rule: "ai_skill_kept",
        group: gettext_noop("Steps"),
        level: "warning",
        places: Enum.map(shut, &kept_place/1)
      }
    ]
  end

  defp kept_words(%{title: title}),
    do: gettext("\"{$title}\" is kept for other workflows.", title: title)

  defp kept_place(shut) do
    %{
      node: shut.step,
      field: "skills",
      message: kept_words(shut),
      detail:
        gettext("Its \"Who may use it\" leaves this workflow out, by its project or its owner."),
      suggestion:
        gettext("Take the skill off the step, or change who may use it on the skill's page.")
    }
  end

  defp place(found),
    do: Map.merge(Unanswered.words(), %{node: found.id, field: "model", detail: found.why})
end
