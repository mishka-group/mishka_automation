# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Notifiers.CountCards do
  @moduledoc """
  Keeps the number beside "Decisions" in the admin menu (#30): after a decision card is made or
  changes, its site's open cards are counted once, after the commit, and put in the core's
  `MishkaCmsCore.Sidebar.Counts` (`automation.decisions`, amber above zero). A new card also tells
  the people who may answer it (`MishkaAutomation.Decisions.Notices.new_card/1`).

  It is an Ash notifier, so it runs after the outermost transaction commits, even when the card
  changes inside another action's transaction (a cancelled run closes its open cards with
  `:close`, inline in the cancel), and never for a change that was rolled back.

  ## Telemetry

  `[:mishka_cms, :automation_card, :counted]` after the count, with `:site_id`; measurement
  `:waiting`.
  """

  use Ash.Notifier

  require Ash.Query

  alias Ash.Notifier.Notification
  alias MishkaAutomation.Decisions.Notices

  @key "automation.decisions"

  @impl true
  def notify(%Notification{action: %{type: type}, data: %{kind: :decision} = wait})
      when type in [:create, :update] do
    if type == :create, do: Notices.new_card(wait)
    count(wait.site_id)
    :ok
  end

  def notify(_notification), do: :ok

  @doc "Counts the open cards of `site_id` and puts the number beside the menu entry."
  @spec count(String.t()) :: non_neg_integer()
  def count(site_id) do
    waiting =
      MishkaAutomation.Wait
      |> Ash.Query.filter(kind == :decision and state == :open)
      |> Ash.count!(tenant: site_id, authorize?: false)

    tone = if waiting > 0, do: :attention, else: :plain
    MishkaCmsCore.Sidebar.Counts.put(@key, waiting, tone, site_id)

    :telemetry.execute([:mishka_cms, :automation_card, :counted], %{waiting: waiting}, %{
      site_id: site_id
    })

    waiting
  end
end
