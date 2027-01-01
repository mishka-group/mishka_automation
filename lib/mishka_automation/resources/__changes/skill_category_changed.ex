# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SkillCategoryChanged do
  @moduledoc """
  Says that a category of skills was added, renamed or removed (`MishkaAutomation.SkillCategory`):
  the telemetry event `[:mishka_cms, :automation_skill_category, :changed]` once it is written, with
  how many skills moved.
  """

  use Ash.Resource.Change

  @changed [:mishka_cms, :automation_skill_category, :changed]

  @doc "The telemetry event of a changed category."
  @spec event() :: [atom()]
  def event, do: @changed

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, category ->
      :telemetry.execute(@changed, %{skills: Map.get(changeset.context, :moved_skills, 0)}, %{
        site_id: category.site_id,
        act: changeset.action_type
      })

      {:ok, category}
    end)
  end
end
