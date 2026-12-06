# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.SignalTriggers do
  @moduledoc """
  The `:signal` action of `MishkaAutomation.Trigger`: something a trigger may listen on arrived on
  the action's site, a named signal (#15, "A signal", `signal/4`) or a CMS event
  (`type: "event"`, `MishkaAutomation.Triggers.Events.heard/3`). Every trigger of the site that
  listens on `name` (`:listening`), and whose "Only when" holds for `payload`
  (`MishkaAutomation.Triggers.OnlyWhen`), gets a `:hear` job with `event_id` and `payload`, and so
  fires (`MishkaAutomation.Resources.Actions.Fire`). It answers how many triggers were queued; the
  cost when no trigger listens is one indexed read, and no site reads nothing.

  When no trigger took it, it emits `MishkaAutomation.Resources.Actions.Fire.unmatched_event/0`
  and a `Logger.debug` line, and stores no signal.
  """

  use Ash.Resource.Actions.Implementation

  require Logger

  alias MishkaAutomation.Resources.Actions.Fire
  alias MishkaAutomation.Trigger
  alias MishkaAutomation.Triggers.OnlyWhen

  @engine %{private: %{ash_oban?: true}}

  @doc """
  Sends the named signal `name` on `site_id`: every trigger of the site that listens on it gets a
  `:hear` job with `payload` and `event_id` (`opts`), and so starts its workflow. Answers how many
  triggers were queued.
  """
  @spec signal(String.t(), String.t(), map(), keyword()) :: non_neg_integer()
  def signal(site_id, name, payload \\ %{}, opts \\ []) do
    MishkaAutomation.signal_triggers!(name, %{payload: payload, event_id: opts[:event_id]},
      tenant: site_id,
      context: @engine
    )
  end

  @impl Ash.Resource.Actions.Implementation
  def run(%{arguments: arguments}, _opts, %{tenant: site_id}),
    do: {:ok, queued(site_id, arguments)}

  defp queued(nil, _arguments), do: 0

  defp queued(site_id, %{type: type, name: name, payload: payload} = arguments) do
    event_id = arguments[:event_id]

    listening =
      Trigger
      |> Ash.Query.for_read(:listening, %{type: type, name: name})
      |> Ash.read!(tenant: site_id, context: @engine)

    listening
    |> Enum.filter(&OnlyWhen.holds?(&1.settings["only_when"], payload))
    |> Enum.map(fn trigger ->
      AshOban.run_trigger(trigger, :hear,
        action_arguments: %{event_id: event_id, payload: payload}
      )
    end)
    |> length()
    |> unmatched(length(listening), %{
      site_id: site_id,
      kind: type,
      name: name,
      event_id: event_id
    })
  end

  defp unmatched(0, listening, meta) do
    :telemetry.execute(Fire.unmatched_event(), %{listening: listening}, meta)

    Logger.debug(fn ->
      "automation: #{meta.kind} #{meta.name} on site #{meta.site_id} matched no trigger " <>
        "(#{listening} listening, none whose condition held)"
    end)

    0
  end

  defp unmatched(queued, _listening, _meta), do: queued
end
