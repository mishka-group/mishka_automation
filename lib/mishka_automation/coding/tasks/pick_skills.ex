# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.PickSkills do
  @moduledoc """
  A coding task a person makes keeps the live version of each skill its `skill_names` names
  (`MishkaAutomation.Coding.Tasks.Skills.picked/3`), or is refused with why. No query without one.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Coding.Tasks.Skills

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    case Changeset.get_argument(changeset, :skill_names) do
      [_one | _more] = names -> pick(changeset, names, actor)
      _none -> changeset
    end
  end

  defp pick(changeset, names, actor) do
    site_id = Changeset.get_attribute(changeset, :site_id) || changeset.to_tenant

    of = %{
      project_id: Changeset.get_attribute(changeset, :project_id),
      owner_id: actor && actor.id
    }

    case Skills.picked(names, site_id, of) do
      {:ok, rows} -> Changeset.force_change_attribute(changeset, :skills, rows)
      {:error, why} -> Changeset.add_error(changeset, field: :skill_names, message: why)
    end
  end
end
