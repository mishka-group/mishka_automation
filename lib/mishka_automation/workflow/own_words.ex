# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.OwnWords do
  @moduledoc """
  What a step says of itself beside its step type: its `effect`, whether it `publishes`, and its
  `risk_class` (`MishkaAutomation.Workflow.Step`), each only ever stricter than the type.

  They are written where a draft is written whole: in code, by a template, or as the text of the
  builder's Code view. The builder carries them through every change (`take/1`) and has no form for
  them, and a text that leaves one out or says less keeps the one the step had (`held/2`). So a step
  is held less strictly only when somebody takes it out, or hands the workflow a whole new draft;
  `MishkaAutomation.Resources.Calculations.VersionChanges.named/2` names such a step (`looser/2`).
  """

  @keys ~w(effect publishes risk_class)
  @reach %{nil => 0, "undoable" => 1, "outside" => 2, "permanent" => 3}

  @doc "Their names in a stored step."
  @spec keys() :: [String.t()]
  def keys, do: @keys

  @doc "Those of the stored `step` that say something."
  @spec take(map()) :: map()
  def take(step),
    do: step |> Map.take(@keys) |> Map.reject(fn {_key, value} -> value in [nil, ""] end)

  @doc """
  `step` held at least as strictly as it `was`.

      iex> was = %{"id" => "pay", "effect" => "permanent", "risk_class" => "payments"}
      iex> MishkaAutomation.Workflow.OwnWords.held(%{"id" => "pay", "effect" => "outside"}, was)
      %{"id" => "pay", "effect" => "permanent", "risk_class" => "payments"}
  """
  @spec held(map(), map() | nil) :: map()
  def held(step, was), do: Map.merge(step, Map.take(was || %{}, looser(was, step)))

  @doc "The names of what `was` says more strictly than `now`: none for a step that was not there."
  @spec looser(map() | nil, map() | nil) :: [String.t()]
  def looser(was, now) when is_nil(was) or is_nil(now), do: []
  def looser(was, now), do: Enum.filter(@keys, &less?(&1, was[&1], now[&1]))

  defp less?("effect", was, now), do: Map.get(@reach, was, 0) > Map.get(@reach, now, 0)
  defp less?("publishes", was, now), do: was == true and now != true
  defp less?("risk_class", was, now), do: was not in [nil, ""] and was != now
end
