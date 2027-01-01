# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.ProviderTest do
  @moduledoc """
  A provider plugin's catalog (#265): the family of a model is its id without its version tokens,
  and a hosted provider's newest model of each family is its current one, which a first key adds.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.AI.Provider

  doctest MishkaAutomation.AI.Provider

  test "a hosted provider marks the newest model of each family as current, one a family" do
    for kind <- [:anthropic, :openai] do
      models = Provider.catalog(kind)
      current = Enum.filter(models, & &1.current?)

      assert current != []
      assert length(current) < length(models)

      assert current |> MapSet.new(&Provider.family(&1.id)) |> MapSet.size() ==
               length(current)
    end
  end

  test "a model the catalog does not know is looked up with no warning in the log" do
    warned =
      ExUnit.CaptureIO.capture_io(:stderr, fn ->
        assert MishkaAutomation.AI.Judge.canonical("nobody-knows-1", %{
                 kind: "anthropic",
                 wire: :anthropic
               }) == nil

        assert {:ok, %{id: "nobody-knows-2", provider: :anthropic}} =
                 Provider.look("anthropic:nobody-knows-2")
      end)

    refute warned =~ "nobody-knows"
  end

  # Every model call asks for its row's address, so the answer may not read the whole catalog again.
  test "a row's address is matched without reading the catalog's providers each time" do
    url = "https://models.example.com/v1"
    assert Provider.listed_at(url) == nil

    {:reductions, before} = Process.info(self(), :reductions)
    for _ <- 1..100, do: assert(Provider.listed_at(url) == nil)
    {:reductions, later} = Process.info(self(), :reductions)

    assert later - before < 100_000
    assert Provider.listed_at("https://api.anthropic.com") == :anthropic
    assert Provider.listed_at("https://opencode.ai/inference/go/anthropic") == :opencode_go
  end
end
