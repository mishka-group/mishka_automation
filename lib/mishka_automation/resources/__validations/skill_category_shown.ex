# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.SkillCategoryShown do
  @moduledoc """
  Keeps one category of a site's skills shown when some are hidden
  (`MishkaAutomation.SkillCategoryOrder`): a new skill needs one to go to.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Skills.Categories

  @impl true
  def validate(changeset, _opts, _context) do
    site_id = Changeset.get_attribute(changeset, :site_id) || changeset.to_tenant

    case Changeset.fetch_change(changeset, :hidden) do
      {:ok, [_one | _more] = hidden} -> shown(Categories.list(site_id), hidden)
      _nothing_hidden -> :ok
    end
  end

  defp shown(list, hidden) do
    if Enum.all?(list, &(&1.value in hidden)),
      do:
        {:error,
         field: :hidden,
         message: gettext("One category stays shown, so a new skill has one to go to.")},
      else: :ok
  end
end
