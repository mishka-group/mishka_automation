# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.PickSkills do
  @moduledoc """
  A coding task a person makes keeps the live version of each skill its `skill_names` names
  (`MishkaAutomation.Coding.Tasks.Skills.picked/3`), or is refused with why. No query without one.

  The person must be one who may read the skills of that site (`Skills.reader?/3`): the
  task hands their text to a machine, which may be the person's own.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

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

    with :ok <- reads(actor, site_id, changeset.context),
         {:ok, rows} <- Skills.picked(names, site_id, of) do
      Changeset.force_change_attribute(changeset, :skills, rows)
    else
      {:error, why} -> Changeset.add_error(changeset, field: :skill_names, message: why)
    end
  end

  defp reads(actor, site_id, context) do
    if Skills.reader?(actor, site_id, Map.take(context, [:shared])),
      do: :ok,
      else:
        {:error,
         gettext("You may not read the skills of this site, so you can give none to a task.")}
  end
end
