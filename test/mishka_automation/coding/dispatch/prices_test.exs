# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Dispatch.PricesTest do
  @moduledoc "What a machine's model costs at most (ADR 0077): the dearest maker, the long question, the cache."

  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Dispatch.Prices
  alias MishkaAutomation.Coding.Machines.Price
  alias MishkaAutomation.{Shapes, Spend}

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

  describe "a price a person typed" do
    defp said(given) do
      {:ok, price} = Price.builder(given)
      price
    end

    test "comes with the dearest of what they left empty" do
      model = Prices.typed(said(%{"model" => "ollama/qwen", "in" => 2, "out" => 8}), nil)

      assert %{provider: "ollama", id: "qwen", typed?: true} = model

      assert %{model: "ollama/qwen", in: 2.0, out: 8.0, cache_read: 2.0, cache_write: 5.0} =
               model.price

      assert %{provider: "anthropic", id: "house-model"} =
               Prices.typed(
                 said(%{"model" => "house-model", "in" => 0, "out" => 0}),
                 "anthropic"
               )
    end

    test "is what the spend counts with, and one of the list is not" do
      model = Prices.typed(said(%{"model" => "ollama/qwen", "in" => 2, "out" => 8}), nil)
      prices = model |> Shapes.to_data() |> Prices.listing()

      assert Decimal.equal?(
               Spend.price(%{
                 model: "qwen",
                 tokens_in: 1_000_000,
                 tokens_out: 500_000,
                 prices: prices
               }),
               6
             )

      listed = "anthropic/claude-haiku-5-5" |> Prices.of() |> Shapes.to_data()
      assert Prices.listing(listed) == nil
    end

    test "is of the model it was typed for" do
      machine = fn model ->
        %{
          agent: "opencode",
          programs: [%{"agent" => "opencode", "model" => model}],
          price: Price.free("ollama/qwen")
        }
      end

      assert %{model: "ollama/qwen"} = price = Price.of(machine.("ollama/qwen"))
      assert Price.free?(price)
      assert Price.of(machine.("ollama/other")) == nil
      assert Price.of(machine.(nil)) == nil
    end
  end
end
