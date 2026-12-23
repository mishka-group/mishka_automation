# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Notifiers.CountBots do
  @moduledoc """
  Keeps the number beside "Bots" in the admin menu (#75: the site's bots): after a bot is made, archived or
  brought back, its site's bots that are not archived are counted once, after the commit, and put in the
  core's `MishkaCmsCore.Sidebar.Counts` (`automation.bots`), as
  `MishkaAutomation.Resources.Notifiers.CountWorkflows` does for workflows.

  Once Oban starts, the `:count_bots` scheduled action of `MishkaAutomation.Bot` (cron `@reboot`) fills the
  number of every site with bots in one query (`count_all/0`).

  ## Telemetry

  `[:mishka_cms, :automation_bot, :counted]` after the count, with `:site_id`; measurement `:bots`.
  """

  use Ash.Notifier

  require Ash.Query

  alias Ash.Notifier.Notification
  alias MishkaAutomation.Bot
  alias MishkaCmsCore.Sidebar.Counts

  @key "automation.bots"
  @counted [:create, :master_create, :archive, :master_archive, :restore, :master_restore]

  @impl true
  def notify(%Notification{action: action, data: bot}) do
    if action.name in @counted, do: count(bot.site_id)
    :ok
  end

  @doc "Counts the bots of every site in one read and puts each site's number; returns them by site."
  @spec count_all() :: %{String.t() => pos_integer()}
  def count_all do
    numbers =
      alive()
      |> Ash.Query.select([:site_id])
      |> Ash.read!(authorize?: false)
      |> Enum.frequencies_by(& &1.site_id)

    Enum.each(numbers, fn {site_id, bots} -> put(site_id, bots) end)
    numbers
  end

  @doc "Counts the bots of `site_id` that are not archived and puts the number beside the menu entry."
  @spec count(String.t()) :: non_neg_integer()
  def count(site_id),
    do:
      alive()
      |> Ash.Query.filter(site_id == ^site_id)
      |> Ash.count!(authorize?: false)
      |> then(&put(site_id, &1))

  defp alive,
    do: Bot |> Ash.Query.for_read(:by_account) |> Ash.Query.filter(is_nil(archived_at))

  defp put(site_id, bots) do
    Counts.put(@key, bots, :plain, site_id)

    :telemetry.execute([:mishka_cms, :automation_bot, :counted], %{bots: bots}, %{
      site_id: site_id
    })

    bots
  end
end
