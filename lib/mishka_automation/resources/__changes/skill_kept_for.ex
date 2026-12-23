# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SkillKeptFor do
  @moduledoc """
  Whom a skill kept for "Only me" (#65, `MishkaAutomation.Skill`'s `who`) is for: the person who
  picks it becomes its `owner`, and a colleague who saves the skill later does not take it over.
  Everyone and some projects name no owner.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    case {Changeset.get_attribute(changeset, :who),
          Changeset.changing_attribute?(changeset, :who)} do
      {:owner, true} ->
        Changeset.force_change_attribute(changeset, :owner_id, actor && Map.get(actor, :id))

      {:owner, false} ->
        changeset

      {_everyone_or_projects, _changing?} ->
        Changeset.force_change_attribute(changeset, :owner_id, nil)
    end
  end
end
