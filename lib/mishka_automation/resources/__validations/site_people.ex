# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.SitePeople do
  @moduledoc """
  The people a row names are people of its own site, or masters: an alert's `people`
  (`MishkaAutomation.Alert`), the people a new workflow's cards ask (`answered_by` of
  `MishkaAutomation.Workflow`'s `:create`), the person a level request's line was seen by
  (`by_id` of `MishkaAutomation.Wait`'s `:put_evidence`). Every id must be such an account, read
  in one count, so a site's row never reaches, nor shows the name of, a person of another site.

  `field` names the attribute or argument that holds the ids, one or a list (`:people` when none
  is given); none passes.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  @impl true
  def init(opts), do: {:ok, Keyword.put_new(opts, :field, :people)}

  @impl true
  def validate(changeset, opts, _context) do
    people =
      changeset
      |> Ash.Changeset.get_argument_or_attribute(opts[:field])
      |> List.wrap()
      |> Enum.uniq()

    site_id = Ash.Changeset.get_attribute(changeset, :site_id) || changeset.to_tenant

    cond do
      people == [] -> :ok
      is_binary(site_id) and count(people, site_id) == length(people) -> :ok
      true -> {:error, field: opts[:field], message: gettext("Pick people of this site.")}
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
