# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.AlertPeople do
  @moduledoc """
  An alert tells only people of its own site, or masters (`MishkaAutomation.Alert`'s `people`):
  every id must be such an account, read in one count, so a site's alert never reaches a person
  of another site.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  @impl true
  def validate(changeset, _opts, _context) do
    people = changeset |> Ash.Changeset.get_attribute(:people) |> List.wrap() |> Enum.uniq()
    site_id = Ash.Changeset.get_attribute(changeset, :site_id) || changeset.to_tenant

    cond do
      people == [] -> :ok
      is_binary(site_id) and count(people, site_id) == length(people) -> :ok
      true -> {:error, field: :people, message: gettext("Pick people of this site.")}
    end
  end

  defp count(people, site_id) do
    MishkaCmsCore.Accounts.User
    |> Ash.Query.filter(id in ^people and (is_nil(site_id) or site_id == ^site_id))
    |> Ash.count(authorize?: false, tenant: nil)
    |> case do
      {:ok, count} -> count
      {:error, _error} -> 0
    end
  end
end
