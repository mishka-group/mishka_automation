# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.RaiseCeiling do
  @moduledoc """
  A member's `raise_to` (`MishkaAutomation.ProjectMember`, "May raise a workflow up to"): the
  highest level they may raise a workflow of the project to. Only a publisher keeps one, so any
  other role clears it. Raising is the owner's and the masters' right, so only they give it or
  change it (`raiser?/1`); a publisher who manages the members
  changes the role and keeps the ceiling as it is, or takes it away.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Workflow.Trust

  @impl true
  def change(changeset, _opts, context) do
    case Changeset.get_attribute(changeset, :role) do
      :publisher -> given(changeset, context.actor)
      _other -> Changeset.force_change_attribute(changeset, :raise_to, nil)
    end
  end

  @doc """
  Whether `actor` gives or changes a ceiling: a master, on All sites or in a site they picked
  (`MishkaCmsCore.Accounts.AdminSite.master?/1`), or a raiser of the site
  (`MishkaAutomation.Workflow.Trust.raiser?/1`).
  """
  @spec raiser?(map() | nil) :: boolean()
  def raiser?(actor), do: MishkaCmsCore.Accounts.AdminSite.master?(actor) or Trust.raiser?(actor)

  defp given(changeset, actor) do
    ceiling = Changeset.get_attribute(changeset, :raise_to)
    given? = not is_nil(ceiling) and ceiling != Map.get(changeset.data, :raise_to)

    case given? and not raiser?(actor) do
      true ->
        Changeset.add_error(changeset,
          field: :raise_to,
          message: gettext("Only the site's owner may say how far a person may raise a level.")
        )

      false ->
        changeset
    end
  end
end
