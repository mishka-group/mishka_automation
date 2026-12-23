# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.TrimChannelEvents do
  @moduledoc """
  The `:trim` action of `MishkaAutomation.ChannelEvent`
  (`MishkaAutomation.Resources.Fragments.ChannelEventTrim`): for the action's site, deletes every
  heard event older than the days its account keeps them (`keep_days`), in one statement and one
  count before it.

  ## Telemetry

    * `[:mishka_cms, :automation_channel, :trimmed]` after each site's trim, with the measurement
      `:count` and the metadata `:site_id`.
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query

  alias MishkaAutomation.ChannelEvent

  @trimmed [:mishka_cms, :automation_channel, :trimmed]

  @doc "The telemetry event of a trim, see the moduledoc."
  @spec trimmed_event() :: [atom()]
  def trimmed_event, do: @trimmed

  @impl Ash.Resource.Actions.Implementation
  def run(input, _opts, context) do
    site_id = input.tenant || context.tenant

    old =
      Ash.Query.filter(
        ChannelEvent,
        inserted_at < datetime_add(now(), -1 * account.keep_days, :day)
      )

    count = Ash.count!(old, tenant: site_id, authorize?: false)

    old
    |> Ash.bulk_destroy(:trimmed, %{},
      tenant: site_id,
      authorize?: false,
      strategy: [:atomic, :stream],
      return_records?: false,
      return_errors?: true
    )
    |> trimmed(count, site_id)
  end

  defp trimmed(%Ash.BulkResult{status: :success}, count, site_id) do
    :telemetry.execute(@trimmed, %{count: count}, %{site_id: site_id})
    {:ok, count}
  end

  defp trimmed(%Ash.BulkResult{errors: errors}, _count, _site_id), do: {:error, errors}
end
