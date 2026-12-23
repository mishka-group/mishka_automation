# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.PurgeEvalResults do
  @moduledoc """
  The `:purge` action of `MishkaAutomation.EvalResult`, run every night for each active site by
  AshOban: deletes the site's eval results, the outcomes of their tries included, older than its
  `MishkaAutomation.Settings.SiteLimits.eval_days/1` ("Keep eval results for", 365 days unless
  set). The runs stay with their counts and reports. Answers how many went.

  It works a slice of 1,000 at a time, outside a transaction, as the search log's purge does
  (`MishkaAutomation.Resources.Actions.PurgeSearches`).

  ## Telemetry

    * `[:mishka_cms, :automation_evals, :results, :purged]` after each slice, with the measurement
      `:count` and the metadata `:site_id`.
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query

  alias MishkaAutomation.EvalResult
  alias MishkaAutomation.Resources.Actions.PurgeSearches
  alias MishkaAutomation.Settings.SiteLimits

  @purged [:mishka_cms, :automation_evals, :results, :purged]

  @doc "The telemetry event of a slice, see the moduledoc."
  @spec purged_event() :: [atom()]
  def purged_event, do: @purged

  @impl Ash.Resource.Actions.Implementation
  def run(input, _opts, context) do
    site_id = input.tenant || context.tenant
    before = DateTime.add(DateTime.utc_now(), -SiteLimits.eval_days(site_id), :day)

    EvalResult
    |> Ash.Query.filter(inserted_at < ^before)
    |> PurgeSearches.slices(site_id, @purged)
  end
end
