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
  which is listed only then. One its live version names already is only said in the Audit.

  A draft with no AI step has no such item and reads nothing; one with AI steps takes at most four
  queries, one more when a step names a skill, and the workflow with its live version when that one
  is kept for some workflows.
  A list asked with no site (a workflow not saved yet) is left as it is.
  """
  use MishkaInstaller.Event.Hook, event: "automation:workflow:to_do", initial: %{priority: 20}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.Unanswered
  alias MishkaAutomation.Resources.Changes.Draft
  alias MishkaAutomation.Skills.Access
  alias MishkaAutomationWeb.Routes

  @impl true
  def call(%{workflow: %{site_id: site_id, draft: draft} = workflow, items: items} = data)
      when is_binary(site_id) and is_list(items) do
    steps = (draft || %{}) |> Draft.get(["steps"]) |> List.wrap()

    case Enum.any?(steps, &Unanswered.ai?/1) do
      true ->
        added = [item(Unanswered.steps(steps, site_id)) | skills(steps, workflow)]
        {:reply, %{data | items: items ++ added}}

      false ->
        {:reply, data}
    end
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

  defp skills(steps, workflow) do
    case Enum.reject(
           Access.shut(steps, Map.get(workflow, :id), workflow.site_id, nil),
           & &1.live?
         ) do
      [] ->
        []

      shut ->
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
