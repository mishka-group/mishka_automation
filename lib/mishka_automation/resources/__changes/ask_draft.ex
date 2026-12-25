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

  With `try: false` it only finds the project: the workflow a bot runs as is kept, at the bot's level
  (`MishkaAutomation.Resources.Fragments.WorkflowBot`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset

  @impl true
  def change(changeset, opts, _context) do
    case Changeset.get_argument(changeset, :project_id) do
      nil -> oldest(changeset, opts)
      id -> put(changeset, id, opts)
    end
  end

  defp oldest(changeset, opts) do
    MishkaAutomation.Project
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.Query.select([:id])
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: changeset.tenant, authorize?: false)
    |> case do
      %{id: id} ->
        put(changeset, id, opts)

      nil ->
        Changeset.add_error(changeset,
          field: :project_id,
          message: gettext("Make a project first: what the answer costs counts in one.")
        )
    end
  end

  defp put(changeset, project_id, opts) do
    case Keyword.get(opts, :try, true) do
      true ->
        Changeset.force_change_attributes(changeset, %{
          project_id: project_id,
          level: 1,
          template_try: true
        })

      false ->
        Changeset.force_change_attribute(changeset, :project_id, project_id)
    end
  end
end
