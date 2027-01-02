# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SkillInCategory do
  @moduledoc """
  Puts a `MishkaAutomation.Skill` in a category of its site (#435) as it is written: the value or the
  name given in `category`, or a name in `new_category`, which is added first as the person who
  writes the skill, in the same transaction; one that is there already is used. A new skill that
  says neither goes to the first category shown. A category the site does not have, another site's
  among them, is refused with the names there are (`MishkaAutomation.Skills.Categories`).

  The category's row is locked while the skill is written, so one removed at that moment
  (`MishkaAutomation.Resources.Changes.SkillCategoryEmptied`) never leaves a skill in it.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.{Scope, SkillCategory}
  alias MishkaAutomation.Skills.Categories
  alias MishkaGervaz.Errors

  @impl true
  def change(changeset, _opts, context) do
    site_id = Changeset.get_attribute(changeset, :site_id) || changeset.to_tenant
    added = Changeset.get_argument(changeset, :new_category)
    given = given(changeset)

    cond do
      is_binary(added) -> added(changeset, added, site_id, context)
      is_binary(given) or changeset.action_type == :create -> put(changeset, given, site_id)
      true -> changeset
    end
  end

  # An update that leaves the category as it is asks nothing, and the attribute's default is no answer.
  defp given(%{defaults: defaults} = changeset) do
    case {:category in defaults, Changeset.fetch_change(changeset, :category)} do
      {false, {:ok, category}} -> category
      _not_given -> nil
    end
  end

  defp put(changeset, given, site_id) do
    list = Categories.list(site_id)

    case {given, Categories.find(list, given)} do
      {nil, _none} -> held(changeset, Categories.first(list), site_id)
      {_given, %{value: value}} -> held(changeset, value, site_id)
      {given, nil} -> refuse(changeset, Categories.unknown(list, given))
    end
  end

  defp held(changeset, value, site_id) do
    changeset
    |> Changeset.force_change_attribute(:category, value)
    |> Changeset.before_action(&still_there(&1, value, site_id))
  end

  defp still_there(changeset, value, site_id) do
    with {:ok, id} <- Ecto.UUID.cast(value),
         nil <- lock(id) do
      refuse(changeset, site_id |> Categories.list() |> gone())
    else
      _there -> changeset
    end
  end

  defp lock(id) do
    SkillCategory
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.lock("FOR KEY SHARE")
    |> Ash.read_one!(authorize?: false)
  end

  defp gone(list) do
    names = list |> Categories.offered() |> Enum.map_join(", ", & &1.name)
    gettext("This category was removed just now. There are {$names}.", names: names)
  end

  # The name is checked as the form is, so a wrong one is said before anything is written.
  defp added(changeset, name, site_id, context) do
    list = Categories.list(site_id)

    case {Categories.find(list, name), Categories.free(list, Categories.squished(name))} do
      {%{value: value}, _taken} ->
        held(changeset, value, site_id)

      {nil, :ok} ->
        changeset
        |> Changeset.force_change_attribute(:category, Categories.first(list))
        |> Changeset.before_action(&add(&1, name, site_id, context))

      {nil, {:error, sentence}} ->
        refuse(changeset, sentence)
    end
  end

  defp add(changeset, name, site_id, %{actor: actor, authorize?: authorize?}) do
    SkillCategory
    |> Changeset.for_create(
      action(actor, site_id),
      params(actor, name, site_id),
      [authorize?: authorize?] ++ Scope.opts(actor, site_id)
    )
    |> Ash.create()
    |> case do
      {:ok, category} -> Changeset.force_change_attribute(changeset, :category, category.id)
      {:error, error} -> refuse(changeset, Errors.extract_error_message(error, SkillCategory))
    end
  end

  # The system writes a skill for every site with no tenant, as a master does.
  defp action(nil, nil), do: :master_create
  defp action(actor, _site_id), do: Scope.action(actor, :create)

  defp params(actor, name, site_id) do
    if is_nil(site_id) or Scope.master?(actor),
      do: %{name: name, site_id: site_id},
      else: %{name: name}
  end

  defp refuse(changeset, sentence),
    do: Changeset.add_error(changeset, field: :category, message: sentence)
end
