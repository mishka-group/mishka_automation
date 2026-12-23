# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.SkillUnused do
  @moduledoc """
  Refuses to remove a `MishkaAutomation.Skill` that an AI step of a workflow names (in its draft or
  its live version, archived ones left out), with how many and the first of them by name. One read
  of the workflows (`MishkaAutomation.Workflow`'s `:holding_skill`), of its site or, for a global
  skill, of every site, without authorization: a workflow the person may not see still names it.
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
    |> unused()
  end

  defp unused({:ok, %{results: []}}), do: :ok

  defp unused({:ok, %{results: workflows, count: count}}),
    do:
      {:error,
       field: :id,
       message:
         gettext(
           ".input {$count :number}\n.match $count\none {{1 workflow uses this skill: {$names}. Take it out of its AI steps first, or turn the skill off.}}\n* {{{$count} workflows use this skill, {$names} among them. Take it out of their AI steps first, or turn the skill off.}}",
           count: count,
           names: Enum.map_join(workflows, ", ", & &1.name)
         )}

  defp unused({:error, error}), do: {:error, error}
end
