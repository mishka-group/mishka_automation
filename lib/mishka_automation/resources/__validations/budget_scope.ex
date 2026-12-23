# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.BudgetScope do
  @moduledoc """
  Holds a new `MishkaAutomation.Budget` to what it is for: the site's budget names nothing, every
  other names its project, workflow or person (`scope_id`), which must be one of the budget's own
  site. One of another site and one that does not exist are refused with the same words, so the
  answer does not tell which ids exist elsewhere. A team's budget is refused until teams of bots
  have rows a site could be read from (#58). One read for a project, a workflow or a person; none
  for the site or a team.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Project, Workflow}
  alias MishkaCmsCore.Accounts.User

  @impl true
  def validate(changeset, _opts, _context) do
    site_id = changeset.tenant || Ash.Changeset.get_attribute(changeset, :site_id)

    changeset
    |> Ash.Changeset.get_attribute(:scope)
    |> check(Ash.Changeset.get_attribute(changeset, :scope_id), site_id)
  end

  defp check(:site, nil, _site_id), do: :ok

  defp check(:site, _id, _site_id),
    do: {:error, field: :scope_id, message: gettext("The site's budget is for no one thing.")}

  defp check(:team, _id, _site_id),
    do: {:error, field: :scope, message: gettext("Automation has no teams of bots yet.")}

  defp check(_scope, nil, _site_id),
    do: {:error, field: :scope_id, message: gettext("Pick what this budget is for.")}

  defp check(scope, id, site_id) when is_binary(site_id) do
    case found?(scope, id, site_id) do
      true -> :ok
      false -> {:error, field: :scope_id, message: gettext("That is not on this site.")}
    end
  end

  defp check(_scope, _id, _site_id),
    do: {:error, field: :scope_id, message: gettext("That is not on this site.")}

  defp found?(:workflow, id, site_id), do: here?(Workflow, id, site_id)
  defp found?(:project, id, site_id), do: here?(Project, id, site_id)

  defp found?(:person, id, site_id) do
    User
    |> Ash.Query.filter(id == ^id and site_id == ^site_id)
    |> Ash.exists?(authorize?: false, tenant: nil)
  end

  defp here?(resource, id, site_id) do
    resource
    |> Ash.Query.filter(id == ^id)
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end
end
