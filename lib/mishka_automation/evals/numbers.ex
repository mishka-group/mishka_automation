# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Numbers do
  @moduledoc """
  The two numbers behind every sentence a suite says (#328), as pure functions.

    * `range/2`: what share of similar work would pass, for one run: the Wilson score interval at
      95% (Wilson 1927; Brown, Cai and DasGupta 2001 for why it and not the plain one: it keeps
      its promise on few examples and never leaves 0 to 1).
    * `compare/3`: whether one run is better than another on the same examples: only the examples
      that changed are read, how many broke and how many were fixed, with the exact McNemar test
      (the two-sided binomial test of an even split). It is the cautious form (Fagerland, Lydersen
      and Laake 2013): "proven" is said only when an even split would turn up less than 1 time in
      20, for every split. 6 against 0, 8 against 1 and 10 against 2 are proven; 5 against 0, 7
      against 1 and 9 against 2 are not. It is worked out in whole numbers, so no rounding decides.

  Under `least/0` examples nothing is said of either, and nothing is made of a split luck alone
  always gives (1 against 0, 2 against 1): one unsteady example does that with nothing changed.
  """

  @z 1.959963984540054
  @least 6

  @typedoc "What a comparison says: proven, only looks so, luck as well, the same, or too few to say."
  @type compared ::
          :better | :worse | :looks_better | :looks_worse | :luck | :even | :same | :too_few

  @doc "The fewest examples anything is said of."
  @spec least() :: pos_integer()
  def least, do: @least

  @doc """
  The lowest and the highest share of similar work that would pass, when `passing` of `of` did.

      iex> {low, high} = MishkaAutomation.Evals.Numbers.range(27, 30)
      iex> {Float.round(low, 4), Float.round(high, 4)}
      {0.7438, 0.9654}
      iex> MishkaAutomation.Evals.Numbers.range(0, 0)
      {0.0, 1.0}
  """
  @spec range(non_neg_integer(), non_neg_integer()) :: {float(), float()}
  def range(_passing, 0), do: {0.0, 1.0}

  def range(passing, of) when passing in 0..of//1 do
    share = passing / of
    z2 = @z * @z
    middle = (share + z2 / (2 * of)) / (1 + z2 / of)
    half = @z * :math.sqrt(share * (1 - share) / of + z2 / (4 * of * of)) / (1 + z2 / of)

    {low(passing, middle - half), high(passing, of, middle + half)}
  end

  # The formula gives exactly 0 and 1 at the ends; floats miss them by a hair.
  defp low(0, _low), do: 0.0
  defp low(_passing, low), do: low

  defp high(of, of, _high), do: 1.0
  defp high(_passing, _of, high), do: high

  @doc """
  What `broke` and `fixed` of `of` compared examples say of the newer run.

      iex> MishkaAutomation.Evals.Numbers.compare(6, 0, 12)
      :worse
      iex> MishkaAutomation.Evals.Numbers.compare(1, 7, 30)
      :looks_better
      iex> MishkaAutomation.Evals.Numbers.compare(1, 0, 30)
      :luck
      iex> MishkaAutomation.Evals.Numbers.compare(1, 0, 3)
      :too_few
  """
  @spec compare(non_neg_integer(), non_neg_integer(), non_neg_integer()) :: compared()
  def compare(_broke, _fixed, of) when of < @least, do: :too_few
  def compare(0, 0, _of), do: :same
  def compare(same, same, _of), do: :even
  def compare(broke, fixed, _of) when broke > fixed, do: say(broke, fixed, :worse, :looks_worse)
  def compare(broke, fixed, _of), do: say(broke, fixed, :better, :looks_better)

  defp say(broke, fixed, proven, looks) do
    case luck(broke, fixed) do
      {all, all} -> :luck
      {ways, all} when 20 * ways < all -> proven
      _between -> looks
    end
  end

  @doc """
  What two separate groups of runs say of the first: `good` of its `of` against `other_good` of `other_of`
  (#342). The two-sided exact test of Fisher, in whole numbers: "proven" is said only when two versions as
  good as each other would come out so far apart less than 1 time in 20.

      iex> alias MishkaAutomation.Evals.Numbers
      iex> Numbers.apart(10, 20, 380, 400)
      :worse
      iex> Numbers.apart(30, 31, 340, 400)
      :looks_better
      iex> {Numbers.apart(10, 20, 200, 400), Numbers.apart(20, 20, 0, 0)}
      {:same, :too_few}
  """
  @spec apart(non_neg_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer()) ::
          compared()
  def apart(_good, of, _other_good, other_of) when of < @least or other_of < @least, do: :too_few

  def apart(good, of, other_good, other_of) do
    proven? = unlikely?(good, of, other_good, other_of)

    case good * other_of - other_good * of do
      0 -> :same
      ahead when ahead > 0 -> if(proven?, do: :better, else: :looks_better)
      _behind -> if(proven?, do: :worse, else: :looks_worse)
    end
  end

  # Of all the ways the good runs could fall into the two groups, those as rare as this one or rarer.
  # `ways` of one split follow from those of the split before, so many runs stay cheap.
  defp unlikely?(good, of, other_good, other_of) do
    all_good = good + other_good
    fewest = max(0, all_good - other_of)
    first = choose(of, fewest) * choose(other_of, all_good - fewest)

    ways =
      Enum.scan(fewest..min(of, all_good)//1, first, fn
        ^fewest, ways ->
          ways

        k, ways ->
          div(ways * (of - k + 1) * (all_good - k + 1), k * (other_of - all_good + k))
      end)

    this = Enum.at(ways, good - fewest)
    20 * Enum.sum_by(ways, &if(&1 <= this, do: &1, else: 0)) < choose(of + other_of, all_good)
  end

  defp choose(of, some) do
    some = min(some, of - some)
    Enum.reduce(1..some//1, 1, fn k, ways -> div(ways * (of - some + k), k) end)
  end

  @doc """
  Whether a split of `broke` against `fixed` is unlikely to be luck: two versions as good as each
  other would give one this uneven less than 1 time in 20.

      iex> for {a, b} <- [{6, 0}, {8, 1}, {10, 2}, {5, 0}, {7, 1}, {9, 2}],
      ...>   do: MishkaAutomation.Evals.Numbers.proven?(a, b)
      [true, true, true, false, false, false]
  """
  @spec proven?(non_neg_integer(), non_neg_integer()) :: boolean()
  def proven?(broke, fixed) do
    {ways, all} = luck(broke, fixed)
    20 * ways < all
  end

  @doc """
  How often luck alone gives a split at least as uneven as `broke` against `fixed`, as
  `{ways, all}`: `ways` in `all` (the two-sided exact McNemar probability).

      iex> MishkaAutomation.Evals.Numbers.luck(6, 0)
      {2, 64}
  """
  @spec luck(non_neg_integer(), non_neg_integer()) :: {pos_integer(), pos_integer()}
  def luck(broke, fixed) do
    changed = broke + fixed
    all = Integer.pow(2, changed)

    {_last, ways} =
      Enum.reduce(0..min(broke, fixed), {1, 0}, fn k, {choose, sum} ->
        {div(choose * (changed - k), k + 1), sum + choose}
      end)

    {min(2 * ways, all), all}
  end
end
