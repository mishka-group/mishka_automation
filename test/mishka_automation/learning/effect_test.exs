# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.EffectTest do
  @moduledoc """
  What a lesson's effect may be said to be (#338): two counts once both sides hold ten answers, never
  a percent and never a proof, and a question when fewer were approved since.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Learning.Effect

  doctest MishkaAutomation.Learning.Effect

  test "under ten answers on a side nothing is said of it" do
    for effect <- [nil, %{before: {9, 9}, since: {10, 10}}, %{before: {9, 10}, since: {0, 9}}] do
      assert Effect.sentence(effect) == "Too early to say."
      assert Effect.short(effect) == "Too early to say"
    end
  end

  test "with ten on both sides it tells the two counts, and that other things changed" do
    effect = %{before: {7, 10}, since: {9, 10}}

    assert plain(Effect.sentence(effect)) ==
             "9 of 10 approved the first time since, 7 of 10 before. Other things changed too."

    assert plain(Effect.short(effect)) == "9 of 10 the first time"
  end

  test "a smaller share since asks whether to retire it, whatever the sizes of the two sides" do
    assert Effect.short(%{before: {8, 10}, since: {30, 50}}) == "Retire it?"
    assert plain(Effect.short(%{before: {8, 10}, since: {40, 50}})) == "40 of 50 the first time"
  end

  # Without the marks that keep a value's own direction.
  defp plain(text), do: String.replace(text, ["\u2068", "\u2069"], "")
end
