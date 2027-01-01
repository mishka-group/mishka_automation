# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.SkillUnused do
  @moduledoc """
  Refuses to remove a `MishkaAutomation.Skill` that a step of a workflow names (in its draft or
  its live version, archived ones left out), with how many and the first of them by name, or that a
  coding task which is not over works with. One read of the workflows (`MishkaAutomation.Workflow`'s
  `:holding_skill`) and, when none names it, one of the tasks (`MishkaAutomation.CodingTask`'s), of its
  site or, for a global skill, of every site, without authorization: work the person may not see still
  needs it.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  @named 3

  @impl true
  def validate(%{data: skill}, _opts, _context) do
    MishkaAutomation.Workflow
    |> Ash.Query.for_read(:holding_skill, %{slug: skill.slug}, tenant: skill.site_id)
    |> Ash.Query.select([:id, :name])
    |> Ash.read(authorize?: false, page: [limit: @named, count: true])
    |> unused(skill)
  end

  defp unused({:ok, %{results: []}}, skill) do
    MishkaAutomation.CodingTask
    |> Ash.Query.for_read(:holding_skill, %{slug: skill.slug}, tenant: skill.site_id)
    |> Ash.count(authorize?: false)
    |> worked_with()
  end

  defp unused({:ok, %{results: workflows, count: count}}, _skill),
    do:
      {:error,
       field: :id,
       message:
         gettext(
           ".input {$count :number}\n.match $count\none {{1 workflow uses this skill: {$names}. Take it out of its steps first, or turn the skill off.}}\n* {{{$count} workflows use this skill, {$names} among them. Take it out of their steps first, or turn the skill off.}}",
           count: count,
           names: Enum.map_join(workflows, ", ", & &1.name)
         )}

  defp unused({:error, error}, _skill), do: {:error, error}

  defp worked_with({:ok, 0}), do: :ok

  defp worked_with({:ok, count}),
    do:
      {:error,
       field: :id,
       message:
         gettext(
           ".input {$count :number}\n.match $count\none {{1 coding task works with this skill. Wait until it is over, or turn the skill off.}}\n* {{{$count} coding tasks work with this skill. Wait until they are over, or turn the skill off.}}",
           count: count
         )}

  defp worked_with({:error, error}), do: {:error, error}
end
