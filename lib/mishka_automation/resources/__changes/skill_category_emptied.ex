# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SkillCategoryEmptied do
  @moduledoc """
  Empties a `MishkaAutomation.SkillCategory` before it is removed: its skills, those of every site
  for one a master made for every site, go to the category `move_to` names, in the action's
  transaction. Without `move_to` a category that holds a skill is not removed.

  The row, and the row of `move_to` when it has one, are locked first and in one order, so a skill
  saved into either at that moment waits (`MishkaAutomation.Resources.Changes.SkillInCategory`) and
  two people who remove each other's target do not wait for each other for ever.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.{Skill, SkillCategory}
  alias MishkaAutomation.Skills.Categories

  @impl true
  def change(changeset, _opts, _context), do: Changeset.before_action(changeset, &emptied/1)

  defp emptied(%{data: category} = changeset) do
    case target(category, Changeset.get_argument(changeset, :move_to)) do
      :unknown ->
        refuse(changeset, gettext("There is no such category for its skills to go to."))

      target ->
        held_still(changeset, category, target, locked([category.id, target[:id]]))
    end
  end

  defp held_still(changeset, category, target, locked) do
    cond do
      category.id not in locked ->
        refuse(changeset, gettext("This category is gone: somebody removed it just now."))

      is_binary(target[:id]) and target.id not in locked ->
        refuse(changeset, gettext("The category its skills go to is gone. Pick another."))

      true ->
        moved(changeset, category, target)
    end
  end

  defp target(_category, nil), do: nil

  defp target(category, given) do
    category.site_id
    |> Categories.list()
    |> Enum.reject(&(&1.id == category.id))
    |> Categories.find(given)
    |> Kernel.||(:unknown)
  end

  defp locked(ids) do
    SkillCategory
    |> Ash.Query.filter(id in ^Enum.filter(ids, &is_binary/1))
    |> Ash.Query.sort(:id)
    |> Ash.Query.lock(:for_update)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.id)
  end

  defp moved(changeset, category, nil) do
    case Ash.exists?(held(category), authorize?: false) do
      true ->
        refuse(
          changeset,
          gettext("This category holds skills. Say in move_to which category they go to.")
        )

      false ->
        changeset
    end
  end

  defp moved(changeset, category, target) do
    %{records: skills} =
      category
      |> held()
      |> Ash.bulk_update!(:sort, %{category: target.value},
        authorize?: false,
        strategy: :atomic,
        return_records?: true,
        select: [:id]
      )

    Changeset.set_context(changeset, %{moved_skills: length(skills)})
  end

  defp held(category), do: Ash.Query.filter(Skill, category == ^category.id)

  defp refuse(changeset, sentence),
    do: Changeset.add_error(changeset, field: :move_to, message: sentence)
end
