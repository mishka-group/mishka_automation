# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Tool do
  @moduledoc """
  "A tool or a skill" of New suite (`automation.tool`, #43): cases about one tool of the site, or one of its
  skills, that a person writes. Each case is a goal. A tool's suite hands it to an agent that has that tool
  alone and reads whether it asked for it, with what, and what it said; a skill's hands it to a step that
  writes with the skill. Nothing a tool would change is changed (`MishkaAutomation.Evals.Trial`).

  A suite is of the tool's name, or of `skill:` and the skill's, its `tests`. It runs again when that tool, a
  rule that covers it or the skill changes (`MishkaAutomation.Evals.AfterChange`). A site has none by itself.
  """

  use MishkaAutomation.Evals.Subject,
    key: "automation.tool",
    label: "A tool or a skill",
    summary: "That an agent uses it right.",
    part: :tools,
    provided: false,
    tries_models: true,
    work: "tasks",
    tries: 3,
    seconds: 240,
    at_once: 2,
    case_form: MishkaAutomation.Evals.Page.WorkflowCaseForm

  use MishkaAutomation.AI.Evals.Small
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.AI.Evals.{Shipped, Small, Workflow}
  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.{Skill, Tools}
  alias MishkaAutomation.Tools.Rights

  @goal "{{input.goal}}"
  @skill "skill:"

  @impl true
  def suite,
    do: %{name: gettext("A tool or a skill"), proves: gettext("An agent uses it right.")}

  @impl true
  def of(%{tests: @skill <> slug}, _asked),
    do: {:ok, written(Shipped.writer(@goal, %{"skills" => [slug]}), gettext("The answer"))}

  def of(%{tests: tool}, _asked) when is_binary(tool),
    do: {:ok, written(Shipped.agent(@goal, %{"tools" => [tool]}), gettext("The agent"))}

  def of(_suite, _asked), do: {:error, gettext("It is of no tool.")}

  defp written([step], name), do: Small.draft(%{"steps" => [Map.put(step, "name", name)]})

  @impl true
  def things(site_id, actor) do
    tools = Catalog.library(site_id)
    lacking = tools |> Enum.map(& &1.name) |> Rights.lacking(actor, site_id)

    skills(site_id, actor) ++
      for %{name: name} <- tools,
          not is_map_key(lacking, name),
          do: %{value: name, label: Tools.name_of(name) <> " · " <> name}
  end

  defp skills(site_id, actor) do
    Skill
    |> Ash.Query.for_read(:for_site, %{site_id: site_id}, actor: actor, tenant: site_id)
    |> Ash.Query.filter(not is_nil(live_version) and is_nil(off_at))
    |> Ash.Query.select([:slug, :title])
    |> Ash.read()
    |> case do
      {:ok, skills} ->
        for %{slug: slug, title: title} <- skills,
            do: %{
              value: @skill <> slug,
              label: gettext("Skill {$name}", name: title || slug) <> " · " <> slug
            }

      {:error, _may_not_read} ->
        []
    end
  end

  @impl true
  defdelegate input(input, context), to: Workflow

  @impl true
  defdelegate asks(input), to: Workflow
end
