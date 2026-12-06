# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.TrimJournal do
  @moduledoc """
  The `:trim` action of `MishkaAutomation.RunEvent` (`MishkaAutomation.Resources.Fragments.JournalTrim`):
  for the action's site, deletes every journal and log line older than the site's
  `MishkaAutomation.Settings.SiteLimits.journal_days/1`, in one statement (and one count before it). It is also the scheduled
  action's list of tenants: every active site.

  ## Telemetry

    * `[:mishka_cms, :automation_journal, :trimmed]` after each site's trim, with the measurement
      `:count` (lines deleted) and the metadata `:site_id` and `:days`.
  """

  use Ash.Resource.Actions.Implementation

  @behaviour AshOban.ListTenants

  require Ash.Query

  @trimmed [:mishka_cms, :automation_journal, :trimmed]

  @doc "The telemetry event of a trim, see the moduledoc."
  @spec trimmed_event() :: [atom()]
  def trimmed_event, do: @trimmed

  @impl Ash.Resource.Actions.Implementation
  def run(input, _opts, context) do
    site_id = input.tenant || context.tenant
    days = MishkaAutomation.Settings.SiteLimits.journal_days(site_id)
    before = DateTime.add(DateTime.utc_now(), -days, :day)

    old = Ash.Query.filter(MishkaAutomation.RunEvent, at < ^before)
    count = Ash.count!(old, tenant: site_id, authorize?: false)

    result =
      old
      |> Ash.bulk_destroy(:trimmed, %{},
        tenant: site_id,
        authorize?: false,
        strategy: [:atomic, :stream],
        return_records?: false,
        return_errors?: true
      )

    case result do
      %Ash.BulkResult{status: :success} ->
        :telemetry.execute(@trimmed, %{count: count}, %{site_id: site_id, days: days})
        {:ok, count}

      %Ash.BulkResult{errors: errors} ->
        {:error, errors}
    end
  end

  @doc """
  Every active site: the tenants the nightly trims and the release of held runs run for
  (`AshOban.ListTenants`).
  """
  @impl AshOban.ListTenants
  def list_tenants(_opts),
    do: Enum.map(MishkaCmsCore.Runtime.States.SiteState.get_active_sites(), & &1.id)
end
