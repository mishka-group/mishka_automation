# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Door.Sums do
  @moduledoc """
  What the models a try asked have cost so far, counted where the calls leave the box: the tokens of
  each model, their dollars at the prices the site signed, and what was refused.

  A call is opened with the most it may cost and closed with what its answer says it used. One that is
  still open when the program dies was paid for all the same, so the next start counts it at that most
  (`read/3`), and so is one whose answer did not say.

  Everything here is pure. `MishkaRunner.Door` holds one, and keeps `dump/1` in the task's folder.
  """

  alias MishkaRunner.Shape

  @listed 20
  @million 1_000_000

  # What makers take for writing into a cache, in prices of a token that is read: 1.25 for minutes, 2 for an
  # hour (Anthropic), 2.5 for twelve (OpenAI). Their pages, read 2026-12-25.
  @dearest_write 2.5

  defstruct prices: %{}, dollars: nil, tokens: %{}, refused: %{}, open: %{}

  @typedoc """
  Tokens of one call. `in` are those the model read anew, beside the two kinds of cached ones. Of the
  `cache_write` ones `cache_write_hour` are kept for an hour: the site counts them at their own price, and the
  one it signed for all of them is high enough for the limit.
  """
  @type used :: %{
          in: non_neg_integer(),
          out: non_neg_integer(),
          cache_read: non_neg_integer(),
          cache_write: non_neg_integer(),
          cache_write_hour: non_neg_integer()
        }

  @type t :: %__MODULE__{
          prices: %{String.t() => MishkaRunner.Envelope.price()},
          dollars: number() | nil,
          tokens: %{String.t() => map()},
          refused: %{{String.t(), String.t()} => pos_integer()},
          open: %{term() => {String.t(), used()}}
        }

  @none %{in: 0, out: 0, cache_read: 0, cache_write: 0, cache_write_hour: 0}
  @kinds Map.keys(@none)

  @doc "No call yet, at `prices`, for `dollars` at most."
  @spec new([MishkaRunner.Envelope.price()], number() | nil) :: t()
  def new(prices \\ [], dollars \\ nil),
    do: %__MODULE__{prices: Map.new(prices, &{&1.model, &1}), dollars: dollars}

  @doc """
  Whether a call of `model` may go out that costs `most` at the most: `:go`, or why it is refused. A
  call beside others that are still open waits (`:wait`) while all of them at their most could pass the
  limit, so a try never spends more than its limit and one call.
  """
  @spec room(t(), String.t(), used()) :: :go | :wait | {:refuse, String.t()}
  def room(%{dollars: nil}, _model, _most), do: :go

  def room(%{prices: prices}, model, _most) when not is_map_key(prices, model),
    do: {:refuse, "No price is known for #{model}, so its limit in dollars could not be kept."}

  def room(sums, model, most) do
    open = for {_ref, {model, most}} <- sums.open, do: price(sums, model, most)

    cond do
      over?(sums) -> {:refuse, "It reached the most it may cost."}
      open == [] -> :go
      spent(sums) + Enum.sum(open) + price(sums, model, most) <= sums.dollars -> :go
      true -> :wait
    end
  end

  @doc "Whether the limit in dollars is reached. It is, too, once a model without a price was asked."
  @spec over?(t()) :: boolean()
  def over?(%{dollars: nil}), do: false

  def over?(sums) do
    spent = spent(sums)
    spent == nil or spent >= sums.dollars
  end

  @doc "The sums with the call `ref` of `model` open, which costs `most` at the most."
  @spec open(t(), term(), String.t(), used()) :: t()
  def open(sums, ref, model, most), do: put_in(sums.open[ref], {model, most})

  @doc """
  The sums once the call `ref` is over: with what it used, `:nothing` for one that was never answered.
  What `used` leaves out counts at the call's most.
  """
  @spec close(t(), term(), map() | :nothing) :: t()
  def close(sums, ref, used) do
    case Map.pop(sums.open, ref) do
      {nil, _open} -> sums
      {_call, open} when used == :nothing -> %{sums | open: open}
      {{model, most}, open} -> add(%{sums | open: open}, model, Map.merge(most, used))
    end
  end

  defp add(sums, model, used) do
    tokens =
      Map.update(sums.tokens, model, Map.put(used, :calls, 1), fn so_far ->
        so_far
        |> Map.merge(used, fn _kind, one, other -> one + other end)
        |> Map.update!(:calls, &(&1 + 1))
      end)

    %{sums | tokens: tokens}
  end

  @doc "The sums with `name` refused once more, a `host` or a `model`; of the first #{@listed} names."
  @spec refuse(t(), String.t(), String.t()) :: t()
  def refuse(%{refused: refused} = sums, what, name) do
    if is_map_key(refused, {what, name}) or map_size(refused) < @listed,
      do: %{sums | refused: Map.update(refused, {what, name}, 1, &(&1 + 1))},
      else: sums
  end

  @doc "The dollars of all of it, or nil when a model that was asked has no price."
  @spec spent(t()) :: number() | nil
  def spent(%{tokens: tokens, prices: prices} = sums) do
    if Enum.all?(tokens, fn {model, _used} -> is_map_key(prices, model) end),
      do: tokens |> Enum.sum_by(fn {model, used} -> price(sums, model, used) end) |> rounded()
  end

  defp rounded(sum), do: Float.round(sum / 1, 6)

  defp price(sums, model, used) do
    %{in: read, out: written} = price = sums.prices[model]

    (used.in * read + used.out * written + used.cache_read * (price[:cache_read] || read) +
       used.cache_write * (price[:cache_write] || @dearest_write * read)) / @million
  end

  @doc "What the report to the site says of them (`test/fixtures/coding/report.json`)."
  @spec said(t()) :: %{String.t() => term()}
  def said(sums) do
    %{
      "tokens" =>
        for {model, used} <- Enum.sort(sums.tokens) do
          used
          |> Map.new(fn {kind, count} -> {to_string(kind), count} end)
          |> Map.put("model", model)
        end,
      "spent" => if(sums.tokens != %{}, do: spent(sums)),
      "refused" =>
        for {{what, name}, times} <- Enum.sort(sums.refused) do
          %{"what" => what, "name" => name, "times" => times}
        end
    }
  end

  @doc "All that has to outlive the program, as data for a file."
  @spec dump(t()) :: map()
  def dump(sums) do
    open =
      for {_ref, {model, most}} <- sums.open,
          do:
            most
            |> Map.new(fn {kind, count} -> {to_string(kind), count} end)
            |> Map.put("model", model)

    sums |> said() |> Map.put("open", open)
  end

  @doc "The sums of `new/2` that go on from what `dump/1` kept; a call that was open then is counted at its most."
  @spec read(t(), map() | nil) :: t()
  def read(sums, nil), do: sums

  def read(sums, kept) do
    tokens =
      for %{"model" => model, "calls" => calls} = one <- kept["tokens"] || [],
          into: %{},
          do: {model, one |> used() |> Map.put(:calls, calls)}

    refused =
      for %{"what" => what, "name" => name, "times" => times} <- kept["refused"] || [],
          into: %{},
          do: {{what, name}, times}

    Enum.reduce(kept["open"] || [], %{sums | tokens: tokens, refused: refused}, fn one, sums ->
      add(sums, one["model"], used(one))
    end)
  end

  defp used(kept), do: Map.new(@kinds, &{&1, kept[to_string(&1)] || 0})

  @doc "The most a call may use that was asked with `bytes` of text, and may be answered with `out` tokens."
  @spec most(non_neg_integer(), pos_integer()) :: used()
  def most(bytes, out), do: %{@none | in: bytes, out: out}

  @doc "Whether `name` is one a model may have, so it can be told to the site."
  @spec name?(term()) :: boolean()
  def name?(name), do: match?({:ok, _read}, Shape.read(%{"name" => name}, name: :model))
end
