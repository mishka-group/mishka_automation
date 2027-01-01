# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Notifiers.CountCards do
  @moduledoc """
  Keeps the number beside "Decisions" in the admin menu (#30): after a decision card is made or
  changes, its site's open cards (those that wait for their note's owner alone apart,
  `MishkaAutomation.Decisions.Audience.unasked/0`) are counted once, after the commit, and put in the core's
  `MishkaCmsCore.Sidebar.Counts` (`automation.decisions`, amber above zero). A new card also tells
  the people who may answer it (`MishkaAutomation.Decisions.Notices.new_card/1`), one that no longer waits
  has those notices taken back (`Notices.take_back/1`), and after any change but
  a reminder and an added line, which let the card wait as it did, the unread reminders of the site say
  what waits now (`Notices.settle_reminders/1`).

  It is an Ash notifier, so it runs after the outermost transaction commits, even when the card
  changes inside another action's transaction (a cancelled run closes its open cards with
  `:close`, inline in the cancel), and never for a change that was rolled back.

  The numbers live in this node's memory, so a node that starts holds none until a card changes.
  Once Oban starts, the `:count_cards` scheduled action of `MishkaAutomation.Wait` (cron
  `@reboot`) fills them for every site with open cards in one query (`count_all/0`), so the menu
  and the thumb bar show the number right after a restart.

  ## Telemetry

  `[:mishka_cms, :automation_card, :counted]` after the count, with `:site_id`; measurement
  `:waiting`.
  """

  use Ash.Notifier

  require Ash.Query

  alias Ash.Notifier.Notification
  alias MishkaAutomation.Decisions.{Audience, Notices}

  @key "automation.decisions"

  @impl true
  def notify(%Notification{action: %{type: type, name: name}, data: %{kind: :decision} = wait})
      when type in [:create, :update] do
    if type == :create, do: Notices.new_card(wait)
    if type == :update and wait.state != :open, do: Notices.take_back(wait)
    count(wait.site_id)
    if name not in [:remind, :agent_add_line], do: Notices.settle_reminders(wait.site_id)
    :ok
  end

  def notify(_notification), do: :ok

  @doc """
  Counts the open cards of every site in one read and puts each site's number beside the menu
  entry, as `count/1` does for one; a site with none gets no entry, which reads as none. Returns
  the numbers by site.
  """
  @spec count_all() :: %{String.t() => pos_integer()}
  def count_all do
    numbers =
      MishkaAutomation.Wait
      |> Ash.Query.filter(^Audience.open_cards())
      |> Ash.Query.select([:site_id])
      |> Ash.read!(action: :engine_read, authorize?: false)
      |> Enum.frequencies_by(& &1.site_id)

    Enum.each(numbers, fn {site_id, waiting} -> put(site_id, waiting) end)
    numbers
  end

  @doc "Counts the open cards of `site_id` and puts the number beside the menu entry."
  @spec count(String.t()) :: non_neg_integer()
  def count(site_id) do
    waiting =
      MishkaAutomation.Wait
      |> Ash.Query.filter(^Audience.open_cards())
      |> Ash.count!(tenant: site_id, authorize?: false)

    put(site_id, waiting)
  end

  defp put(site_id, waiting) do
    tone = if waiting > 0, do: :attention, else: :plain
    MishkaCmsCore.Sidebar.Counts.put(@key, waiting, tone, site_id)

    :telemetry.execute([:mishka_cms, :automation_card, :counted], %{waiting: waiting}, %{
      site_id: site_id
    })

    waiting
  end
end
