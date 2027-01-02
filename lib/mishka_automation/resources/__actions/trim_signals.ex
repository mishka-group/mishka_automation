# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.TrimSignals do
  @moduledoc """
  The `:trim` action of `MishkaAutomation.Signal` (`MishkaAutomation.Resources.Fragments.SignalTrim`):
  for the action's site, deletes every signal older than the site's `signal_days`
  (`MishkaAutomation.Triggers.Defaults`), in one statement and one count before it, and the counts
  of its triggers' minutes and its doors' days as old (`MishkaAutomation.StartCount`, `MishkaAutomation.GuardCount`) and what came to its workflows' doors
  (`MishkaAutomation.Arrival`) in one more each. What waits there for a person stays 30 days more, the
  longest its card may wait.

  ## Telemetry

    * `[:mishka_cms, :automation_signals, :trimmed]` after each site's trim, with the measurement
      `:count` and the metadata `:site_id` and `:days`.
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query

  alias MishkaAutomation.Triggers.Defaults

  @trimmed [:mishka_cms, :automation_signals, :trimmed]

  @doc "The telemetry event of a trim, see the moduledoc."
  @spec trimmed_event() :: [atom()]
  def trimmed_event, do: @trimmed

  @impl Ash.Resource.Actions.Implementation
  def run(input, _opts, context) do
    site_id = input.tenant || context.tenant
    days = Defaults.get("signal_days", site_id)
    before = DateTime.add(DateTime.utc_now(), -days, :day)

    %Ash.BulkResult{status: :success} =
      MishkaAutomation.StartCount
      |> Ash.Query.filter(minute < ^before)
      |> Ash.bulk_destroy(:trimmed, %{},
        tenant: site_id,
        authorize?: false,
        strategy: [:atomic, :stream],
        return_errors?: true
      )

    %Ash.BulkResult{status: :success} =
      MishkaAutomation.GuardCount
      |> Ash.Query.filter(day < ^DateTime.to_date(before))
      |> Ash.bulk_destroy(:trimmed, %{},
        tenant: site_id,
        authorize?: false,
        strategy: [:atomic, :stream],
        return_errors?: true
      )

    %Ash.BulkResult{status: :success} =
      MishkaAutomation.Arrival
      |> Ash.Query.filter(
        inserted_at < ^before and (state != :held or inserted_at < ^waited(before))
      )
      |> Ash.bulk_destroy(:trimmed, %{},
        tenant: site_id,
        authorize?: false,
        strategy: [:atomic, :stream],
        return_errors?: true
      )

    %Ash.BulkResult{status: :success} =
      MishkaAutomation.GatheredEvent
      |> Ash.Query.filter(
        not is_nil(gathered_at) and
          heard_at <
            ^DateTime.add(DateTime.utc_now(), -Defaults.get("dedupe_hours", site_id), :hour)
      )
      |> Ash.bulk_destroy(:forget, %{},
        tenant: site_id,
        authorize?: false,
        strategy: [:atomic, :stream],
        return_errors?: true
      )

    old = Ash.Query.filter(MishkaAutomation.Signal, inserted_at < ^before)
    count = Ash.count!(old, tenant: site_id, authorize?: false)

    old
    |> Ash.bulk_destroy(:trimmed, %{},
      tenant: site_id,
      authorize?: false,
      strategy: [:atomic, :stream],
      return_records?: false,
      return_errors?: true
    )
    |> trimmed(count, site_id, days)
  end

  defp trimmed(%Ash.BulkResult{status: :success}, count, site_id, days) do
    :telemetry.execute(@trimmed, %{count: count}, %{site_id: site_id, days: days})
    {:ok, count}
  end

  defp trimmed(%Ash.BulkResult{errors: errors}, _count, _site_id, _days), do: {:error, errors}

  # A card waits 720 hours at most (`MishkaAutomation.StepType.Human`).
  defp waited(before), do: DateTime.add(before, -30, :day)
end
