# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.ConnectionUsers do
  @moduledoc """
  A connection's or a skill's "Who may use it" (the `who` and `project_ids` of
  `MishkaAutomation.Connection` and `MishkaAutomation.Skill`) names what it can: "People of these
  projects" needs at least one project, and every project is one of the record's own site, read in
  one count. Everyone on the site and Only me name no project.

  A record with no `who` (`MishkaAutomation.CheckPack`) is for every project while it names none:
  `validate {ConnectionUsers, who: false}`.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  @impl true
  def validate(changeset, opts, _context) do
    ids = changeset |> Ash.Changeset.get_attribute(:project_ids) |> List.wrap() |> Enum.uniq()
    site_id = Ash.Changeset.get_attribute(changeset, :site_id) || changeset.to_tenant

    case {who(opts[:who], ids, changeset), ids} do
      {:projects, []} ->
        {:error, field: :project_ids, message: gettext("Pick at least one project.")}

      {:projects, ids} ->
        own(ids, site_id)

      _other ->
        :ok
    end
  end

  defp who(false, [], _changeset), do: nil
  defp who(false, _ids, _changeset), do: :projects
  defp who(_own, _ids, changeset), do: Ash.Changeset.get_attribute(changeset, :who)

  defp own(ids, site_id) when is_binary(site_id) do
    MishkaAutomation.Project
    |> Ash.Query.filter(id in ^ids)
    |> Ash.count(authorize?: false, tenant: site_id)
    |> case do
      {:ok, count} when count == length(ids) -> :ok
      _other -> {:error, field: :project_ids, message: gettext("Pick projects of this site.")}
    end
  end

  defp own(_ids, _site_id),
    do: {:error, field: :project_ids, message: gettext("Pick projects of this site.")}
end
