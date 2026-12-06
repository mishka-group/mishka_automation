# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.StoreSignal do
  @moduledoc """
  How every `MishkaAutomation.Signal` is stored (`:store`, `:refused`): what arrived is kept cut
  down (`cut/1`), and once the signal is written
  `MishkaAutomation.Resources.Actions.Fire.fired_event/0` is emitted with its site, trigger,
  workflow, source and outcome.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Resources.Actions.Fire

  @impl true
  def change(changeset, _opts, _context) do
    payload = Changeset.get_attribute(changeset, :payload)

    changeset
    |> Changeset.force_change_attribute(:payload, cut(payload))
    |> Changeset.after_action(fn _changeset, signal ->
      :telemetry.execute(Fire.fired_event(), %{}, %{
        site_id: signal.site_id,
        trigger_id: signal.trigger_id,
        workflow_id: signal.workflow_id,
        source: signal.source,
        outcome: signal.outcome
      })

      {:ok, signal}
    end)
  end

  @doc """
  What arrived, as a signal keeps it: every value under a name that reads like a secret hidden
  (`MishkaAutomation.Engine.Lines.received/1`), text cut to 300 characters, at most 40 names a
  level and four levels deep.
  """
  @spec cut(term()) :: map()
  def cut(payload) when is_map(payload), do: payload |> Lines.received() |> shortened(0)
  def cut(_payload), do: %{}

  defp shortened(map, depth) when is_map(map) and depth < 4,
    do:
      map
      |> Enum.take(40)
      |> Map.new(fn {key, value} -> {to_string(key), shortened(value, depth + 1)} end)

  defp shortened(list, depth) when is_list(list) and depth < 4,
    do: list |> Enum.take(40) |> Enum.map(&shortened(&1, depth + 1))

  defp shortened(text, _depth) when is_binary(text) and byte_size(text) > 300,
    do: String.slice(text, 0, 300) <> "…"

  defp shortened(value, _depth) when is_map(value) or is_list(value), do: "…"
  defp shortened(value, _depth), do: value
end
