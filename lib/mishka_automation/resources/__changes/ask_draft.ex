# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.AskDraft do
  @moduledoc """
  Where the draft of a question asked in one call lives (`:create_ask`, #269): hidden and swept a
  day later as a try is (`template_try`), at level 1, in the site's oldest project, since a
  workflow belongs to one and the question names none. A site with no project is told to make one,
  on `project_id`. One query.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, _context) do
    MishkaAutomation.Project
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.Query.select([:id])
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: changeset.tenant, authorize?: false)
    |> case do
      %{id: id} ->
        Changeset.force_change_attributes(changeset, %{
          project_id: id,
          level: 1,
          template_try: true
        })

      nil ->
        Changeset.add_error(changeset,
          field: :project_id,
          message: gettext("Make a project first: a workflow belongs to one.")
        )
    end
  end
end
