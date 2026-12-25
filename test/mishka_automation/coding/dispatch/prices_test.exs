# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Dispatch.PricesTest do
  @moduledoc "What a machine's model costs at most (ADR 0077): the dearest maker, the long question, the cache."

  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Dispatch.Prices
  alias MishkaAutomation.Spend

  defp listed(spec, kind),
    do: spec |> Spend.listing() |> get_in([:cost, kind]) |> Decimal.to_float()

  test "a model that costs more for a long question counts at that" do
    assert %{provider: "anthropic", name: "anthropic/claude-haiku-5-5", price: price} =
             Prices.of("anthropic/claude-haiku-5-5")

    assert price.model == "anthropic/claude-haiku-5-5"
    assert_in_delta price.in, listed("anthropic:claude-haiku-5-5", :input) * 5, 0.0001
    assert_in_delta price.out, listed("anthropic:claude-haiku-5-5", :output) * 5, 0.0001
    assert_in_delta price.cache_write, price.in * 2.5, 0.0001
  end

  test "a model alone is of the agent's maker, and without one counts at the dearest that lists it" do
    named = Prices.of("anthropic:claude-haiku-5-5")
    assert %{provider: "anthropic", price: price} = Prices.of("claude-haiku-5-5", "anthropic")
    assert price.out == named.price.out
    assert Prices.of("claude-haiku-5-5").price.out >= named.price.out
  end

  test "each price is there, and none of the cache is below a price that is known" do
    for name <- ["openai/gpt-5.5", "claude-sonnet-5"] do
      assert %{price: price} = Prices.of(name)
      assert price.in > 0 and price.out > 0 and price.cache_read > 0
      assert price.cache_write >= price.in * 2.5
    end
  end

  test "a model nobody lists has none" do
    assert Prices.of("made-up-model-1") == nil
    assert Prices.of("anthropic/made-up-model-1") == nil
    assert Prices.of("nobody/made-up") == nil
  end
end
