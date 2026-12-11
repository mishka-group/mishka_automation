# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Level do
  @moduledoc """
  The live numbers of memory runs the dashboard draws (#142), sent each second by
  `MishkaAutomation.Memory.Keeper` on each busy site's topic, `topic/1`
  (`MishkaAutomation.Topics.memory/1`), as `{:automation_memory_level, level}`:

      %{
        node: :"a@host",
        site_id: "…",
        in_flight: 12,
        per_second: 40,
        workflows: %{"workflow id" => %{in_flight: 3, started: 120, ok: 118, failed: 2, …}}
      }

  `in_flight` is this node's runs in flight of the site; `per_second` its starts in the last full
  second; each workflow's counts are this node's since the last flush (at most a minute), as
  `MishkaAutomation.Memory.Stats.counts/1` gives them, with its runs in flight. Each node sends its
  own; a page adds them up. A site is busy while it has a run in flight or a count; the second
  after it went quiet it is sent once more, with zeros, so a page never keeps a stale number.

  It reads two small ETS selects and the counts table: the counts' rows are one a workflow that ran
  this minute, never one a run.
  """

  alias MishkaAutomation.Memory.{Admission, Stats}

  @pubsub MishkaCmsCore.PubSub

  @doc "The topic a site's live numbers are sent on."
  @spec topic(String.t()) :: String.t()
  def topic(site_id), do: "automation:memory:#{site_id}:level"

  @doc """
  Sends each busy site's level, and a last one of zeros to each site of `shown` (the sites sent
  the second before) that went quiet. Answers the sites it sent this second.
  """
  @spec publish(MapSet.t(String.t())) :: MapSet.t(String.t())
  def publish(shown) do
    in_flight = Admission.workflows()
    counts = Stats.by_site()

    busy =
      in_flight
      |> Map.keys()
      |> Enum.concat(Map.keys(counts))
      |> Enum.reject(&is_nil/1)
      |> MapSet.new()

    second = System.system_time(:second) - 1

    Enum.each(busy, fn site_id ->
      send_level(site_id, %{
        in_flight: Admission.in_flight(site_id),
        per_second: Admission.per_second(site_id, second),
        workflows: workflows(Map.get(in_flight, site_id, %{}), Map.get(counts, site_id, %{}))
      })
    end)

    shown
    |> MapSet.difference(busy)
    |> Enum.each(&send_level(&1, %{in_flight: 0, per_second: 0, workflows: %{}}))

    busy
  end

  defp workflows(in_flight, counts) do
    in_flight
    |> Map.keys()
    |> Enum.concat(Map.keys(counts))
    |> Map.new(fn workflow_id ->
      {workflow_id,
       counts
       |> Map.get(workflow_id, %{})
       |> Map.put(:in_flight, Map.get(in_flight, workflow_id, 0))}
    end)
  end

  defp send_level(site_id, level) do
    message = {:automation_memory_level, Map.merge(level, %{node: node(), site_id: site_id})}
    Phoenix.PubSub.broadcast(@pubsub, topic(site_id), message)
  end
end
