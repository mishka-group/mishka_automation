# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.PurgeEvalResults do
  @moduledoc """
  The `:purge` action of `MishkaAutomation.EvalResult`, run every night for each active site by
  AshOban: deletes the site's eval results, the outcomes of their tries included, older than its
  `MishkaAutomation.Settings.SiteLimits.eval_days/1` ("Keep eval results for", 365 days unless
  set), and its removed cases older than `MishkaAutomation.Settings.SiteLimits.case_days/1` ("Keep a
  removed eval case for", 90). The runs stay with their counts and reports. Answers how many went.

  It works a slice of 1,000 at a time, outside a transaction, as the search log's purge does
  (`MishkaAutomation.Resources.Actions.PurgeSearches`).

  ## Telemetry

    * `[:mishka_cms, :automation_evals, :results, :purged]` after each slice, with the measurement
      `:count` and the metadata `:site_id`;
    * `[:mishka_cms, :automation_evals, :cases, :purged]` after each slice of removed cases, the same.
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query

  alias MishkaAutomation.{EvalCase, EvalResult}
  alias MishkaAutomation.Resources.Actions.PurgeSearches
  alias MishkaAutomation.Settings.SiteLimits

  @purged [:mishka_cms, :automation_evals, :results, :purged]
  @purged_cases [:mishka_cms, :automation_evals, :cases, :purged]

  @doc "The telemetry event of a slice, see the moduledoc."
  @spec purged_event() :: [atom()]
  def purged_event, do: @purged

  @impl Ash.Resource.Actions.Implementation
  def run(input, _opts, context) do
    site_id = input.tenant || context.tenant
    before = &DateTime.add(DateTime.utc_now(), -&1, :day)
    results_before = before.(SiteLimits.eval_days(site_id))
    removed_before = before.(SiteLimits.case_days(site_id))

    results = Ash.Query.filter(EvalResult, inserted_at < ^results_before)

    cases =
      EvalCase
      |> Ash.Query.for_read(:removed, %{}, tenant: site_id, authorize?: false)
      |> Ash.Query.filter(removed_at < ^removed_before)

    with {:ok, gone} <- PurgeSearches.slices(results, site_id, @purged),
         {:ok, removed} <- PurgeSearches.slices(cases, site_id, @purged_cases) do
      {:ok, gone + removed}
    end
  end
end
