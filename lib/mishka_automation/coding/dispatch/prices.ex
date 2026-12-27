# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Dispatch.Prices do
  @moduledoc """
  What the model a machine names costs (#24, ADR 0072), from the price list of the AI steps
  (`MishkaAutomation.Spend`).

  A machine names a model as its agent does: `maker/model`, or the model alone, which is then of the maker of
  its agent (`MishkaAutomation.Coding.Agent`), or of any when it has none. A limit in dollars must not be
  passed because a price was taken too low, so each price is the dearest there is: of the makers that may be
  meant, of a long question or a busy hour where that costs more, and for writing to the cache at least 2.5 times
  a token that is read anew, the most a maker takes. What a call cost in the end, `Spend` says.

  What a person said of the model on the page of the machine (`MishkaAutomation.Coding.Machines.Price`) comes
  before the list: a model that runs on that machine is in no list, or costs nothing there. It is `typed?`, and
  the spend of the site counts with the same numbers (`listing/1`).
  """

  alias MishkaAutomation.Coding.Machines.Price
  alias MishkaAutomation.Spend

  @cache_write 2.5
  # What a question may meet that nobody chose.
  @met ~w(input_tokens pricing_period)

  @type model :: %{
          name: String.t(),
          provider: String.t() | nil,
          id: String.t(),
          typed?: boolean(),
          price: %{
            model: String.t(),
            in: float(),
            out: float(),
            cache_read: float(),
            cache_write: float()
          }
        }

  @doc "The model `name`, which an agent of `maker` asks, with its price for 1M tokens; nil without one. No query."
  @spec of(String.t(), String.t() | nil) :: model() | nil
  def of(name, maker \\ nil) do
    name
    |> listed(maker)
    |> Enum.flat_map(&priced(name, &1))
    |> Enum.max_by(&{&1.price.out, &1.price.in}, fn -> nil end)
  end

  @doc "The model `name` of an agent of `maker` with the `price` a person said, as `of/2` answers one."
  @spec typed(Price.t(), String.t() | nil) :: model()
  def typed(%{model: name, in: read} = said, maker) do
    {provider, id} =
      case {maker, String.split(name, "/", parts: 2)} do
        {nil, [provider, id]} -> {provider, id}
        {maker, _the_model_alone} -> {maker, name}
      end

    price = %{
      model: name,
      in: read / 1,
      out: said.out / 1,
      cache_read: (said.cache_read || read) / 1,
      cache_write: (said.cache_write || read * @cache_write) / 1
    }

    %{name: name, provider: provider, id: id, typed?: true, price: price}
  end

  @doc "The prices of a `typed?` model, kept as data, as `MishkaAutomation.Spend` counts with; nil for one of the list."
  @spec listing(map()) :: map() | nil
  def listing(%{"typed?" => true, "price" => price}),
    do: %{
      input: price["in"],
      output: price["out"],
      cache_read: price["cache_read"],
      cache_write: price["cache_write"],
      cache_write_hour: price["cache_write"]
    }

  def listing(_of_the_list), do: nil

  defp listed(name, nil) do
    with [maker, id] <- String.split(name, ["/", ":"], parts: 2),
         {:ok, model} <- LLMDB.model({maker, id}) do
      [model]
    else
      _the_model_alone -> Enum.filter(LLMDB.models(), &(&1.id == name))
    end
  end

  defp listed(name, maker) do
    case LLMDB.model({maker, name}) do
      {:ok, model} -> [model]
      {:error, _another_maker} -> listed(name, nil)
    end
  end

  defp priced(name, %{provider: provider, id: id} = model) do
    case Spend.listing("#{provider}:#{id}").cost do
      %{input: _read, output: _written} = cost ->
        parts = met(model)
        read = dearest(cost, :input, parts)

        price = %{
          model: name,
          in: read,
          out: dearest(cost, :output, parts),
          cache_read: if(cost[:cache_read], do: dearest(cost, :cache_read, parts), else: read),
          cache_write: max(dearest(cost, :cache_write, parts), read * @cache_write)
        }

        [%{name: name, provider: to_string(provider), id: id, typed?: false, price: price}]

      _no_price ->
        []
    end
  end

  # The parts of its price that hold for a long question or at some hours.
  defp met(%{pricing: %{components: [_one | _more] = parts}}) do
    for %{applies_when: %{} = conditions} = part <- parts,
        conditions != %{} and Enum.all?(Map.keys(conditions), &(to_string(&1) in @met)),
        do: part
  end

  defp met(_one_price), do: []

  defp dearest(cost, kind, parts) do
    rates =
      for %{id: "token." <> of, rate: rate} <- parts,
          is_number(rate) and String.starts_with?(of, to_string(kind)),
          do: rate

    times =
      for %{multiplier: times, applies_to: ["token.*"]} <- parts, is_number(times), do: times

    Enum.max([number(cost[kind]) | rates]) * Enum.max([1.0 | times])
  end

  defp number(nil), do: 0.0
  defp number(price), do: Decimal.to_float(price)
end
