# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.TrimChannelEvents do
  @moduledoc """
  The `:trim` action of `MishkaAutomation.ChannelEvent`
  (`MishkaAutomation.Resources.Fragments.ChannelEventTrim`): for the action's site, deletes every
  heard event and every message sent (`MishkaAutomation.ChannelDelivery`) older than the days their
  account keeps them (`keep_days`), each in one statement and one count before it. What a bot was asked there goes with
  them (`MishkaAutomation.Bots.Forget.old/1`). The rooms and the
  linked people of an account that was disconnected longer than 30 days ago go too, so connecting it
  again before then brings them back, and so do the link codes that were used or ended.

  ## Telemetry

    * `[:mishka_cms, :automation_channel, :trimmed]` after each site's trim, with the measurement
      `:count` and the metadata `:site_id`.
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query

  alias MishkaAutomation.{
    ChannelDelivery,
    ChannelEvent,
    ChannelIdentity,
    ChannelLinkCode,
    ChannelRoom
  }

  alias MishkaAutomation.Bots.Forget

  @trimmed [:mishka_cms, :automation_channel, :trimmed]

  @doc "The telemetry event of a trim, see the moduledoc."
  @spec trimmed_event() :: [atom()]
  def trimmed_event, do: @trimmed

  @impl Ash.Resource.Actions.Implementation
  def run(input, _opts, context) do
    site_id = input.tenant || context.tenant

    with {:ok, heard} <- trim(ChannelEvent, site_id),
         {:ok, sent} <- trim(ChannelDelivery, site_id),
         {:ok, rooms} <- forget(ChannelRoom, site_id),
         {:ok, people} <- forget(ChannelIdentity, site_id),
         {:ok, codes} <- old_codes(site_id) do
      count = heard + sent + rooms + people + codes + Forget.old(site_id)
      :telemetry.execute(@trimmed, %{count: count}, %{site_id: site_id})
      {:ok, count}
    end
  end

  defp trim(resource, site_id) do
    resource
    |> Ash.Query.filter(inserted_at < datetime_add(now(), -1 * account.keep_days, :day))
    |> delete(site_id)
  end

  defp forget(resource, site_id) do
    resource
    |> Ash.Query.filter(account.state == :disconnected and account.ended_at < ago(30, :day))
    |> delete(site_id)
  end

  defp old_codes(site_id) do
    ChannelLinkCode
    |> Ash.Query.filter(not is_nil(used_at) or until < now())
    |> delete(site_id)
  end

  defp delete(old, site_id) do
    count = Ash.count!(old, tenant: site_id, authorize?: false)

    old
    |> Ash.bulk_destroy(:trimmed, %{},
      tenant: site_id,
      authorize?: false,
      strategy: [:atomic, :stream],
      return_records?: false,
      return_errors?: true
    )
    |> case do
      %Ash.BulkResult{status: :success} -> {:ok, count}
      %Ash.BulkResult{errors: errors} -> {:error, errors}
    end
  end
end
