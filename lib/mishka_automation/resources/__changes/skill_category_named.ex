# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SkillCategoryNamed do
  @moduledoc """
  Keeps the name of a `MishkaAutomation.SkillCategory` for its creates and renames: squished, with
  its `key`, when it is free in the list of its site (`MishkaAutomation.Skills.Categories.free/2`)
  and, for a new one, while the site adds fewer than the limit.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Skills.Categories

  @impl true
  def change(changeset, _opts, _context) do
    case Changeset.get_attribute(changeset, :name) do
      name when is_binary(name) -> named(changeset, Categories.squished(name))
      _none -> changeset
    end
  end

  defp named(changeset, name) do
    # A person's own create names its site by the tenant alone, a master's by `site_id`.
    site_id = Changeset.get_attribute(changeset, :site_id) || changeset.to_tenant
    list = Categories.list(site_id)

    with :ok <- room(changeset, list, site_id),
         :ok <- list |> others(changeset.data.id) |> Categories.free(name) do
      Changeset.force_change_attributes(changeset, %{name: name, key: Categories.key(name)})
    else
      {:error, sentence} -> Changeset.add_error(changeset, field: :name, message: sentence)
    end
  end

  # A rename is free to change the case of its own name.
  defp others(list, nil), do: list
  defp others(list, id), do: Enum.reject(list, &(&1.id == id))

  defp room(%{action_type: :create}, list, site_id) do
    most = Categories.limits().most

    if Enum.count(list, &(&1.kind == :own and &1.site_id == site_id)) < most,
      do: :ok,
      else:
        {:error,
         gettext("At most {$most} categories can be added here. Remove one first.", most: most)}
  end

  defp room(_rename, _list, _site_id), do: :ok
end
