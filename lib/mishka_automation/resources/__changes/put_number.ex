# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutNumber do
  @moduledoc """
  Gives a new `MishkaAutomation.Run` the next number of its site (#29's "Run #48,214"): each site
  counts from 1. In the create's transaction, a lock held for the site until it commits
  (`pg_advisory_xact_lock`) makes two runs started at once take two numbers, then the site's
  highest number is read (one aggregate); two queries per start. The number is unique in its site
  (identity `:number_in_site`).
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, _context) do
    Changeset.before_action(changeset, &number/1)
  end

  defp number(%{tenant: site_id} = changeset) when is_binary(site_id) do
    repo = AshPostgres.DataLayer.Info.repo(changeset.resource, :mutate)
    Ecto.Adapters.SQL.query!(repo, "SELECT pg_advisory_xact_lock(hashtext($1))", [lock(site_id)])

    highest = Ash.max!(changeset.resource, :number, tenant: site_id, authorize?: false) || 0
    Changeset.force_change_attribute(changeset, :number, highest + 1)
  end

  defp number(changeset), do: changeset

  defp lock(site_id), do: "mishka_automation_run_number:" <> site_id
end
