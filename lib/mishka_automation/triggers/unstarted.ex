# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.Unstarted do
  @moduledoc """
  What a trigger heard last when it started nothing (#147): the workflow's own change, a workflow
  that is not live, a run that could not start. The workflow's Triggers tab says it on the
  trigger's card with the sentence the signal keeps (`MishkaAutomation.Signal`), so nobody has to
  ask why no run came.

  Only the newest signal of the last day counts: once a trigger starts a run again, its card says
  nothing more. A call refused for its signature and a repeated id are not told here, they are in
  the site's log of signals.
  """

  require Ash.Query

  alias MishkaAutomation.Signal

  @told [:skipped, :failed]

  @doc """
  The newest signal of each of `triggers` (of the site `site_id`) that started nothing, by the
  trigger's id. One query; ask it with triggers the reader was given.
  """
  @spec by_trigger([MishkaAutomation.Trigger.t()], String.t()) :: %{String.t() => struct()}
  def by_trigger([], _site_id), do: %{}

  def by_trigger(triggers, site_id) do
    ids = Enum.map(triggers, & &1.id)
    since = DateTime.add(DateTime.utc_now(), -1, :day)

    Signal
    |> Ash.Query.filter(trigger_id in ^ids and sandbox == false and inserted_at >= ^since)
    |> Ash.Query.distinct(:trigger_id)
    |> Ash.Query.distinct_sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.select([:trigger_id, :outcome, :note, :inserted_at])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.filter(&(&1.outcome in @told and is_binary(&1.note)))
    |> Map.new(&{&1.trigger_id, &1})
  end
end
