# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutNumber do
  @moduledoc """
  Gives a new `MishkaAutomation.Run` the next number of its site (#29's "Run #48,214"): each site
  counts from 1. In the create's transaction, a lock held for the site until it commits
  (`pg_advisory_xact_lock`) makes two runs started at once take two numbers, then the site's
  highest number is read (one aggregate); two queries per start. The number is unique in its site
  (identity `:number_in_site`). A trial of an eval suite (`trial_of_id`) takes none.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, _context) do
    Changeset.before_action(changeset, &number/1)
  end

  defp number(%{action: %{name: :try_example}} = changeset),
    do: Changeset.force_change_attribute(changeset, :number, nil)

  defp number(%{tenant: site_id} = changeset) when is_binary(site_id) do
    repo = AshPostgres.DataLayer.Info.repo(changeset.resource, :mutate)
    lock(repo, site_id)

    highest = Ash.max!(changeset.resource, :number, tenant: site_id, authorize?: false) || 0
    Changeset.force_change_attribute(changeset, :number, highest + 1)
  end

  defp number(changeset), do: changeset

  @doc """
  Takes the site's numbering lock in `repo`'s open transaction, held until it commits: whoever
  numbers runs of `site_id` (a start, or a seed writing runs in bulk) takes it first.
  """
  @spec lock(module(), String.t()) :: :ok
  def lock(repo, site_id) do
    lock = "mishka_automation_run_number:" <> site_id
    Ecto.Adapters.SQL.query!(repo, "SELECT pg_advisory_xact_lock(hashtext($1))", [lock])
    :ok
  end
end
