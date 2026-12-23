# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.Stopped do
  @moduledoc """
  The "Use a CMS tool" steps of a draft whose tool no run may use as the site stands
  (`MishkaAutomation.StepType.ToolCall.stands/3`): turned off in the Library, set to Never, a
  person's only, under a rule of Never allowed, a reader of what belongs to one person alone
  (`MishkaAutomation.Hub.Rules.one_persons/0`, which no rule opens to a run), or nothing installed
  has it; and those a rule stops with the very values written in the step
  (`MishkaAutomation.StepType.ToolCall.by_input/4`). No run gets past such a step, so the builder's
  Audit says it on the step
  (`MishkaAutomationWeb.Builder.Audit`, `tool_stopped`, `never_allowed` and `tool_values`) and holds
  the publish, which is refused with the same words
  (`MishkaAutomation.Resources.Changes.Publish`). A try in the sandbox calls no tool that changes
  something, and a version already live stays live: its starts wait, and its page
  says for what (`MishkaAutomation.Engine.Needs`).

  No query for a draft with no such step. Else the person the workflow runs as, whom a rule may be
  about, is read (`MishkaAutomation.Tools.Rights.runs_as/3`); the rules are kept in memory.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.StepType.ToolCall
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Tools.{Rights, Use}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @one_persons Rules.one_persons()

  @typedoc """
  One step: its `id` and `name`, what stops its `tool`, how to change it, and what that is: the tool
  as it stands (`:tool`), the site's Never allowed (`:never_allowed`) or the step's own values
  (`:values`).
  """
  @type found :: %{
          id: String.t() | nil,
          name: String.t() | nil,
          message: String.t(),
          suggestion: String.t(),
          by: :tool | :never_allowed | :values
        }

  @doc "The stopped steps of `draft`, read for the person the workflow `workflow_id` runs as."
  @spec of_workflow(map() | nil, String.t(), String.t() | nil, map() | nil) :: [found()]
  def of_workflow(draft, site_id, workflow_id, viewer) do
    case calls(draft) do
      [] ->
        []

      calls ->
        owner =
          workflow_id
          |> Rights.runs_as(site_id, viewer)
          |> AccessPermissions.with_permissions()

        steps(calls, site_id, owner)
    end
  end

  @doc "The \"Use a CMS tool\" steps of `draft`, each with its tool, in their order."
  @spec calls(map() | nil) :: [{map(), String.t()}]
  def calls(%{"steps" => steps}) when is_list(steps),
    do: for(step <- steps, tool = Use.tool_of(step), do: {step, tool})

  def calls(_draft), do: []

  @doc "Those of `calls` whose tool no run of `owner` may use on `site_id`."
  @spec steps([{map(), String.t()}], String.t(), map() | nil) :: [found()]
  def steps(calls, site_id, owner) do
    stands =
      calls
      |> Enum.uniq_by(&elem(&1, 1))
      |> Map.new(fn {_step, name} ->
        tool = Tools.of(name, site_id)
        {name, {tool, ToolCall.stands(tool, site_id, owner)}}
      end)

    for {step, name} <- calls,
        {tool, stand} = stands[name],
        {by, {message, suggestion}} <-
          stand |> stopped(tool) |> or_values(tool, step, site_id, owner) do
      %{id: step["id"], name: step["name"], message: message, suggestion: suggestion, by: by}
    end
  end

  defp stopped(%{cap: :never}, %{resource: resource, name: name}) when resource in @one_persons do
    [
      tool:
        {plain("default", gettext_noop("Its tool {$tool} reads what belongs to one person alone"),
           tool: name
         ), gettext("Take the step out: no run reads it, whatever the rules of the site say.")}
    ]
  end

  defp stopped(stand, %{name: name}) do
    case {said(stand, name), stand} do
      {nil, _runs_or_asks} -> []
      {said, %{source: :blocked}} -> [never_allowed: said]
      {said, _tool_as_it_stands} -> [tool: said]
    end
  end

  defp or_values([], tool, step, site_id, owner) do
    case ToolCall.by_input(tool, site_id, owner, step["settings"]["args"]) do
      {:now, %{cap: cap}} when cap in [:never, :person] ->
        [
          values:
            {gettext("A rule stops its tool with these values"),
             gettext("Hand the tool another value, or take the step out.")}
        ]

      _may_run ->
        []
    end
  end

  defp or_values(stopped, _tool, _step, _site_id, _owner), do: stopped

  defp said(:missing, tool),
    do:
      {plain("default", gettext_noop("No installed extension has its tool {$tool}"), tool: tool),
       gettext("Pick another tool in the step's Setup, or bring back what has this one.")}

  defp said(:off, tool),
    do:
      {plain("default", gettext_noop("Its tool {$tool} is turned off"), tool: tool),
       gettext("Turn it on, on its own page in Library, Tools, or take the step out.")}

  defp said(%{cap: :never, source: :blocked}, tool),
    do:
      {plain("default", gettext_noop("This site never allows the tool {$tool}"), tool: tool),
       gettext("Take the step out, or lift the rule under Autonomy levels, Never allowed.")}

  defp said(%{cap: :never, source: :policy}, tool),
    do:
      {plain("default", gettext_noop("Its tool {$tool} is set to Never"), tool: tool),
       gettext("Change it on the tool's Policy tab in Library, Tools, or take the step out.")}

  defp said(%{cap: :never}, tool),
    do:
      {plain("default", gettext_noop("A rule sets its tool {$tool} to Never"), tool: tool),
       gettext(
         "The tool's Policy tab in Library, Tools names the rule. Change the rule there, or take the step out."
       )}

  defp said(%{cap: :person}, tool),
    do:
      {plain("default", gettext_noop("Only a person may use its tool {$tool}"), tool: tool),
       gettext("Take the step out: a person does this in the admin, not a workflow.")}

  defp said(_runs_or_asks, _tool), do: nil
end
