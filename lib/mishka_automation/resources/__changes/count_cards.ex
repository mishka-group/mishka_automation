# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.CountCards do
  @moduledoc """
  Keeps the number beside "Decisions" in the admin menu (#30): after a decision card is made or
  changes, its site's open cards are counted once, after the commit, and put in the core's
  `MishkaCmsCore.Sidebar.Counts` (`automation.decisions`, amber above zero). A new card also tells
  the people who may answer it (`MishkaAutomation.Decisions.Notices.new_card/1`).

  ## Telemetry

  `[:mishka_cms, :automation_card, :counted]` after the count, with `:site_id`; measurement
  `:waiting`.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias MishkaAutomation.Decisions.Notices

  @key "automation.decisions"

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_transaction(changeset, fn
      changeset, {:ok, %{kind: :decision} = wait} ->
        if changeset.action_type == :create, do: Notices.new_card(wait)
        count(wait.site_id)
        {:ok, wait}

      _changeset, result ->
        result
    end)
  end

  @impl true
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}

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
