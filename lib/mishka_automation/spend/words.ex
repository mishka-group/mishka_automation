# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.Words do
  @moduledoc """
  How every page, log line and card says what some calls cost, from their cost in US dollars and
  how many of them have no full price (`cost_from` `:none` or `:partial` of their usage rows, the
  `unpriced_calls` of a day line): their model has none, or the call was cut before it answered
  (`MishkaAutomation.Spend.Cut`). A cost nobody knows is never shown as free: "no price" when
  none of the calls has one, "$0.03+" when some have none, and an amount that rounds to nothing
  reads "<$0.01". Only calls that really cost nothing read "$0.00".
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Spend.Page
  alias MishkaCmsCore.Localized

  @doc """
  What `cost` reads as with `places` decimals (2 unless given), `unpriced` of its calls having no
  full price:

      iex> alias MishkaAutomation.Spend.Words
      iex> Words.cost(Decimal.new("0.034"), 0, 3)
      "$0.034"
      iex> Words.cost(Decimal.new("0.0004"), 0)
      "<$0.01"
      iex> Words.cost(Decimal.new("0.03"), 2)
      "$0.03+"
      iex> Words.cost(Decimal.new(0), 11)
      "no price"
      iex> Words.cost(Decimal.new(0), 0)
      "$0.00"
  """
  @spec cost(Decimal.t(), non_neg_integer(), non_neg_integer()) :: String.t()
  def cost(cost, unpriced, places \\ 2) do
    case {Decimal.gt?(cost, 0), unpriced} do
      {false, 0} -> Page.money(cost, places)
      {false, _some} -> none()
      {true, 0} -> amount(cost, places)
      {true, _some} -> amount(cost, places) <> "+"
    end
  end

  defp amount(cost, places) do
    least = Decimal.new(1, 1, -places)

    case Decimal.lt?(cost, least) do
      true -> "<" <> Page.money(least, places)
      false -> Page.money(cost, places)
    end
  end

  @doc """
  What `cost` reads as in whole dollars, cut down, as the band's tiles write it, `unpriced` of its
  calls having no full price. Under one dollar it reads as `cost/3` writes it, never "$0":

      iex> alias MishkaAutomation.Spend.Words
      iex> Words.dollars(Decimal.new("412.6"), 0)
      "$412"
      iex> Words.dollars(Decimal.new("412.6"), 3)
      "$412+"
      iex> Words.dollars(Decimal.new(0), 3)
      "no price"
      iex> Words.dollars(Decimal.new("0.0004"), 0)
      "<$0.01"
      iex> Words.dollars(Decimal.new("0.5"), 0)
      "$0.50"
  """
  @spec dollars(Decimal.t(), non_neg_integer()) :: String.t()
  def dollars(cost, unpriced) do
    cents? = Decimal.gt?(cost, 0) and Decimal.lt?(cost, 1)

    case {unknown?(cost, unpriced), unpriced} do
      _under_a_dollar when cents? -> cost(cost, unpriced)
      {true, _some} -> none()
      {false, 0} -> Page.dollars(cost)
      {false, _some} -> Page.dollars(cost) <> "+"
    end
  end

  @doc """
  What `cost` reads as against `cap`, a text; a cost nobody knows is told apart from its limit,
  since "no price of $60" says nothing:

      iex> alias MishkaAutomation.Spend.Words
      iex> MishkaCmsCore.Localized.unmark(Words.of(Decimal.new("0.03"), 2, "$60"))
      "$0.03+ of $60"
      iex> MishkaCmsCore.Localized.unmark(Words.of(Decimal.new(0), 2, "$60"))
      "no price, limit $60"
  """
  @spec of(Decimal.t(), non_neg_integer(), String.t()) :: String.t()
  def of(cost, unpriced, cap) do
    case unknown?(cost, unpriced) do
      true -> gettext("no price, limit {$cap}", cap: cap)
      false -> gettext("{$spent} of {$cap}", spent: cost(cost, unpriced), cap: cap)
    end
  end

  @doc "That a budget counts no call whose price is not known, a whole sentence."
  @spec not_counted() :: String.t()
  def not_counted,
    do: gettext("Calls whose cost is not known do not count towards the budget.")

  @doc "What a money field takes, said beside it before a person types: \"From 1 to 5,000 US dollars.\""
  @spec range(number() | Decimal.t(), number() | Decimal.t()) :: String.t()
  def range(least, most),
    do:
      dgettext("mishka_gervaz", "From {$least} to {$most} US dollars.",
        least: Localized.number(least),
        most: Localized.number(most)
      )

  @doc ~s(A cost no price is known for: "no price".)
  @spec none() :: String.t()
  def none, do: gettext("no price")

  @doc "Whether nothing is known of `cost`: some of its calls have no price and none of them has one."
  @spec unknown?(Decimal.t(), non_neg_integer()) :: boolean()
  def unknown?(cost, unpriced), do: unpriced > 0 and not Decimal.gt?(cost, 0)

  @doc "What a cost says on hover when `unpriced` of its calls have no full price; nil when all have one."
  @spec title(non_neg_integer()) :: String.t() | nil
  def title(0), do: nil

  def title(unpriced),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} call has no full cost: its model has no full price in the price list, or the call was cut before it ended.}}\n* {{{$count} calls have no full cost: their model has no full price in the price list, or they were cut before they ended.}}",
        count: unpriced
      )
end
