# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.AskDraft do
  @moduledoc """
  Where the draft of a question asked in one call lives (`:create_ask`, #269): hidden and swept a
  day later as a try is (`template_try`), at level 1, in the project the caller names
  (`project_id`), else in the site's oldest, since a workflow belongs to one and a question names
  none. A site with no project is told to make one, on `project_id`. One query, none with a
  project given.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, _context) do
    case Changeset.get_argument(changeset, :project_id) do
      nil -> oldest(changeset)
      id -> put(changeset, id)
    end
  end

  defp oldest(changeset) do
    MishkaAutomation.Project
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.Query.select([:id])
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: changeset.tenant, authorize?: false)
    |> case do
      %{id: id} ->
        put(changeset, id)

      nil ->
        Changeset.add_error(changeset,
          field: :project_id,
          message: gettext("Make a project first: a workflow belongs to one.")
        )
    end
  end

  defp put(changeset, project_id),
    do:
      Changeset.force_change_attributes(changeset, %{
        project_id: project_id,
        level: 1,
        template_try: true
      })
end
