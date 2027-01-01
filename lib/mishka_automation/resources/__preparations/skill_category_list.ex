# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.SkillCategoryList do
  @moduledoc """
  Answers `MishkaAutomation.SkillCategory`'s `:for_site` with every category the site's forms offer
  (`MishkaAutomation.Skills.Categories.offered/2`), not only the rows: an agent reads the one list a
  person picks from. A shipped or a plugin's category is a record without an `id`.
  """

  use Ash.Resource.Preparation

  alias MishkaAutomation.SkillCategory
  alias MishkaAutomation.Skills.Categories

  @impl true
  def prepare(query, _opts, context) do
    site_id = own(context.actor) || query.tenant || Ash.Query.get_argument(query, :site_id)

    Ash.Query.after_action(query, fn _query, rows ->
      {:ok, rows |> Categories.listed(site_id) |> Categories.offered() |> Enum.map(&record/1)}
    end)
  end

  defp own(%{site_id: site_id}), do: site_id
  defp own(_nobody), do: nil

  defp record(entry),
    do: struct(SkillCategory, Map.take(entry, [:id, :site_id, :name, :key]))
end
