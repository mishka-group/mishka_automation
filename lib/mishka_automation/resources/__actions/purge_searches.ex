# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.PurgeSearches do
  @moduledoc """
  The `:purge` action of `MishkaAutomation.KnowledgeSearch`, run every night for each active
  site by AshOban: deletes the site's searches older than its
  `MishkaAutomation.Settings.SiteLimits.knowledge_search_days/1` ("Keep the Knowledge search log
  for", 365 days unless set). A run's reads keep what they read (`KnowledgeRead`, whose
  `search_id` is cleared) and the notes' finds of each day (`KnowledgeNoteDay`) stay. Answers how
  many went.

  It works a slice of 1,000 at a time, outside a transaction, as the receipts' purge does
  (`MishkaAutomation.Resources.Actions.PurgeReceipts`): one short read of the
  `(site_id, inserted_at)` index finds the slice's last row, then one statement deletes the
  range up to it, so the page and search never wait on the purge for longer than one slice.

  ## Telemetry

    * `[:mishka_cms, :automation_knowledge, :searches, :purged]` after each slice, with the
      measurement `:count` and the metadata `:site_id`.
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query

  alias MishkaAutomation.KnowledgeSearch
  alias MishkaAutomation.Resources.Actions.PurgeReceipts
  alias MishkaAutomation.Settings.SiteLimits

  @purged [:mishka_cms, :automation_knowledge, :searches, :purged]
  @slice 1_000

  @doc "The telemetry event of a slice, see the moduledoc."
  @spec purged_event() :: [atom()]
  def purged_event, do: @purged

  @doc "How many searches one slice deletes at most."
  @spec slice() :: pos_integer()
  def slice, do: @slice

  @impl Ash.Resource.Actions.Implementation
  def run(input, _opts, context) do
    site_id = input.tenant || context.tenant
    before = DateTime.add(DateTime.utc_now(), -SiteLimits.knowledge_search_days(site_id), :day)

    KnowledgeSearch
    |> Ash.Query.filter(inserted_at < ^before)
    |> slices(site_id, @purged)
  end

  @doc """
  Deletes the rows of `query` (a resource with `inserted_at` and a destroy `:purged`) on `site_id` a
  slice at a time, telling `event` after each; answers how many went.
  """
  @spec slices(Ash.Query.t(), String.t(), [atom()]) :: {:ok, non_neg_integer()} | {:error, term()}
  def slices(query, site_id, event), do: slices(query, site_id, event, 0)

  defp slices(query, site_id, event, done) do
    case removed(query, site_id) do
      {:ok, 0} ->
        {:ok, done}

      {:ok, count} ->
        :telemetry.execute(event, %{count: count}, %{site_id: site_id})
        slices(query, site_id, event, done + count)

      {:error, _error} = error ->
        error
    end
  end

  defp removed(query, site_id) do
    with {:ok, last} <- last_of(query, site_id) do
      query |> up_to(last) |> PurgeReceipts.destroy_slice(site_id)
    end
  end

  # The slice's last row, or none when fewer than a slice are left: a short walk of the index.
  defp last_of(query, site_id) do
    query
    |> Ash.Query.sort(inserted_at: :asc, id: :asc)
    |> Ash.Query.select([:id, :inserted_at])
    |> Ash.Query.offset(@slice - 1)
    |> Ash.Query.limit(1)
    |> Ash.read(tenant: site_id, authorize?: false)
  end

  defp up_to(query, []), do: query

  defp up_to(query, [%{inserted_at: at, id: id}]),
    do: Ash.Query.filter(query, inserted_at <= ^at and (inserted_at < ^at or id <= ^id))
end
