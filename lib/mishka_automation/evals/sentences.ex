# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Sentences do
  @moduledoc """
  The one place a suite's numbers become words (#328, the table of the plan on #25). Every page,
  drawer and gate that says how a run went asks here, so the same numbers never read two ways.

    * A share is always said with its counts, and a range in words. Under 20 examples it is said
      in tens ("between 6 and 10 in 10"), from 20 in hundreds, so the words are never finer than
      the examples; under #{MishkaAutomation.Evals.Numbers.least()} no range is said.
    * A comparison says what got worse and what got better first, then one of four: it is unlikely
      to be luck, it only looks so, it can be luck, or it cannot be told. How many examples were left out, and
      why, is said beside it.

  No sentence uses the words of statistics.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Numbers

  @doc """
  How often it works, from one run: `passing` of `of` examples, called `work` ("questions").

      iex> MishkaAutomation.Evals.Sentences.range(37, 40, "questions") |> unmarked()
      "37 of 40 passed. On similar questions expect between 80 and 97 in 100."
  """
  @spec range(non_neg_integer(), non_neg_integer(), String.t()) :: String.t()
  def range(_passing, 0, _work), do: gettext("No example gave a result.")

  def range(passing, of, work),
    do: Enum.join([passed(passing, of), expect(passing, of, work)], " ")

  @doc "The counts alone: \"37 of 40 passed.\""
  @spec passed(non_neg_integer(), non_neg_integer()) :: String.t()
  def passed(passing, of),
    do: gettext("{$passing} of {$of} passed.", passing: passing, of: of)

  defp expect(1, 1, _work),
    do: gettext("One example shows that it can work, not how often.")

  defp expect(_passing, 1, _work),
    do: gettext("One example is too few to say how often it works.")

  defp expect(all, all, _work) when all < 6,
    do: gettext("{$Few} examples show that it can work, not how often.", Few: spelled(all))

  defp expect(_passing, of, _work) when of < 6,
    do: gettext("{$Few} examples are too few to say how often it works.", Few: spelled(of))

  defp expect(passing, of, _work) when of <= 10,
    do:
      gettext("{$Few} examples are few: expect it to work {$range}.",
        Few: spelled(of),
        range: times(passing, of)
      )

  defp expect(passing, of, work),
    do: gettext("On similar {$work} expect {$range}.", work: work, range: often(passing, of))

  @doc """
  The range alone, in the words every sentence uses: "between 74 and 97 in 100", "at least 6 in
  10".
  """
  @spec often(non_neg_integer(), pos_integer()) :: String.t()
  def often(passing, of) do
    case bounds(passing, of) do
      {:about, low, unit} ->
        gettext("about {$low} in {$unit}", low: low, unit: unit)

      {:least, low, unit} ->
        gettext("at least {$low} in {$unit}", low: low, unit: unit)

      {:most, high, unit} ->
        gettext("at most {$high} in {$unit}", high: high, unit: unit)

      {low, high, unit} ->
        gettext("between {$low} and {$high} in {$unit}", low: low, high: high, unit: unit)
    end
  end

  # The same range after "expect it to work", for a few examples.
  defp times(passing, of) do
    case bounds(passing, of) do
      {:about, low, unit} ->
        gettext("about {$low} times in {$unit}", low: low, unit: unit)

      {:least, low, unit} ->
        gettext("at least {$low} times in {$unit}", low: low, unit: unit)

      {:most, high, unit} ->
        gettext("at most {$high} times in {$unit}", high: high, unit: unit)

      {low, high, unit} ->
        gettext("between {$low} and {$high} times in {$unit}", low: low, high: high, unit: unit)
    end
  end

  defp bounds(passing, of) do
    {low, high} = Numbers.range(passing, of)
    unit = if(of < 20, do: 10, else: 100)

    case {round(low * unit), round(high * unit)} do
      {same, same} -> {:about, same, unit}
      {low, _high} when passing == of -> {:least, low, unit}
      {_low, high} when passing == 0 -> {:most, high, unit}
      {low, high} -> {low, high, unit}
    end
  end

  @doc """
  How a run stands at its `bar` (a percent): above it, under it for sure, or under it with too
  few examples to be sure; nil when nothing was counted.
  """
  @spec bar(non_neg_integer(), non_neg_integer(), pos_integer()) :: String.t() | nil
  def bar(_passing, 0, _bar), do: nil

  def bar(passing, of, bar) do
    {_low, high} = Numbers.range(passing, of)

    cond do
      passing * 100 >= bar * of -> reached(div(passing * 100, of), bar)
      bar == 100 -> not_every(of - passing)
      high * 100 < bar -> gettext("It is under its bar of {$bar}%.", bar: bar)
      true -> under(of, bar)
    end
  end

  defp reached(share, bar),
    do: gettext("{$share}% passed here, and the bar is {$bar}%.", share: share, bar: bar)

  defp not_every(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Every case must pass, and 1 did not.}}\n* {{Every case must pass, and {$count} did not.}}",
        count: count
      )

  defp under(1, bar),
    do: gettext("It is under its bar of {$bar}%, but 1 example cannot prove it.", bar: bar)

  defp under(of, bar),
    do:
      gettext("It is under its bar of {$bar}%, but {$of} examples cannot prove it.",
        bar: bar,
        of: of
      )

  @doc """
  What changed between two runs: `broke` got worse and `fixed` got better of `of` examples that
  could be compared.
  """
  @spec comparison(non_neg_integer(), non_neg_integer(), non_neg_integer()) :: String.t()
  def comparison(_broke, _fixed, 0), do: gettext("No example could be compared.")

  def comparison(broke, fixed, of) do
    said = Numbers.compare(broke, fixed, of)
    [changed(broke, fixed), meaning(said, broke, of)] |> Enum.reject(&is_nil/1) |> Enum.join(" ")
  end

  defp changed(0, 0), do: gettext("No example changed.")

  defp changed(broke, fixed) when fixed > broke,
    do: gettext("{$fixed} got better, {$broke} got worse.", fixed: fixed, broke: broke)

  defp changed(broke, fixed),
    do: gettext("{$broke} got worse, {$fixed} got better.", fixed: fixed, broke: broke)

  defp meaning(:same, _broke, _of), do: nil

  defp meaning(:too_few, _broke, 1),
    do: gettext("With only one example, that can be luck.")

  defp meaning(:too_few, _broke, of),
    do: gettext("{$Few} examples are too few to tell a change from luck.", Few: spelled(of))

  defp meaning(:even, _broke, _of), do: gettext("Neither is better by that.")

  defp meaning(:luck, _broke, _of), do: gettext("That can be luck.")

  defp meaning(proven, _broke, _of) when proven in [:better, :worse],
    do: gettext("That is unlikely to be luck.")

  defp meaning(:looks_better, _broke, of),
    do: gettext("It looks better, but {$of} examples cannot prove it.", of: of)

  defp meaning(:looks_worse, broke, of),
    do:
      gettext("It looks worse, but {$of} examples cannot prove it. Look at the {$broke}.",
        of: of,
        broke: broke
      )

  @doc """
  What a new version that was asked `count` examples did, from the counts of
  `MishkaAutomation.Evals.Report.Publish`: the ones that must pass and don't, else how it stands beside
  what is live (`before_after/1`).

      iex> kept = %{"same" => 2, "better" => 0, "worse" => 0, "new" => 0, "compared" => 2}
      iex> kept |> Map.put("must_count", 1) |> MishkaAutomation.Evals.Sentences.asked(2) |> Enum.map(&unmarked/1)
      ["The new version fails 1 of the 2 examples it was asked, and that one must pass."]
      iex> %{"must_count" => 0} |> MishkaAutomation.Evals.Sentences.asked(1) |> Enum.map(&unmarked/1)
      ["We asked the new version 1 of your examples."]
  """
  @spec asked(map(), non_neg_integer()) :: [String.t()]
  def asked(%{"must_count" => must}, 1) when must > 0,
    do: [gettext("The new version fails the one example it was asked, and that one must pass.")]

  def asked(%{"must_count" => must}, count) when must > 0,
    do: [
      gettext(
        ".input {$must :number}\n.match $must\none {{The new version fails 1 of the {$count} examples it was asked, and that one must pass.}}\n* {{The new version fails {$must} of the {$count} examples it was asked, and those must pass.}}",
        must: must,
        count: count
      )
    ]

  def asked(kept, count) do
    asked =
      gettext(
        ".input {$count :number}\n.match $count\none {{We asked the new version 1 of your examples.}}\n* {{We asked the new version {$count} of your examples.}}",
        count: count
      )

    [asked | List.wrap(before_after(kept))]
  end

  @doc """
  What a draft did to the examples its live version answered too, from the counts of
  `MishkaAutomation.Evals.Report.Publish`; nil when it has nothing beside it.

      iex> %{"same" => 9, "better" => 3, "worse" => 0, "new" => 0, "compared" => 12}
      ...> |> MishkaAutomation.Evals.Sentences.before_after()
      ...> |> unmarked()
      "9 answers are as good. 3 are better. It looks better, but 12 examples cannot prove it."
  """
  @spec before_after(map()) :: String.t() | nil
  def before_after(%{"compared" => of, "worse" => worse, "better" => better} = kept)
      when of > 0 do
    [
      as_good(kept["same"]),
      if(better > 0,
        do:
          gettext(
            ".input {$count :number}\n.match $count\none {{1 is better.}}\n* {{{$count} are better.}}",
            count: better
          )
      ),
      if(worse > 0, do: gettext("{$count} got worse.", count: worse)),
      if(kept["new"] > 0,
        do:
          gettext(
            ".input {$count :number}\n.match $count\none {{1 is new.}}\n* {{{$count} are new.}}",
            count: kept["new"]
          )
      ),
      worse |> Numbers.compare(better, of) |> meaning(worse, of)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  def before_after(_nothing_beside), do: nil

  defp as_good(0), do: nil

  defp as_good(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 answer is as good.}}\n* {{{$count} answers are as good.}}",
        count: count
      )

  @doc "What \"unlikely to be luck\" means, for the drawer of the number."
  @spec luck() :: String.t()
  def luck,
    do:
      gettext(
        "If both versions were equally good, a split this uneven would turn up less than 1 time in 20."
      )

  @doc """
  What `run` says when it ended before its last example: at its cap, or at the site's month
  (`MishkaAutomation.Evals.Month`); nil when every one ran.
  """
  @spec ended_early(map()) :: String.t() | nil
  def ended_early(%{left_out: left, cases: ran, about: %{"month" => limit}}) when left > 0,
    do:
      gettext("It ran {$ran} of {$of}. The ${$limit} that evals may spend in a month is used.",
        ran: ran,
        of: ran + left,
        limit: limit
      )

  def ended_early(%{left_out: left, cases: ran}) when is_integer(left) and left > 0,
    do: capped(ran, ran + left)

  def ended_early(_whole), do: nil

  @doc """
  What a run at its cap says: how many of its examples ran.

      iex> MishkaAutomation.Evals.Sentences.capped(14, 40) |> unmarked()
      "It ran 14 of 40. The cap was reached."
  """
  @spec capped(non_neg_integer(), pos_integer()) :: String.t()
  def capped(ran, of),
    do: gettext("It ran {$ran} of {$of}. The cap was reached.", ran: ran, of: of)

  @doc """
  How many examples answer now one way and now another; nil for none.

      iex> MishkaAutomation.Evals.Sentences.unsteady(1) |> unmarked()
      "1 is unsteady: it passes on some tries and not on others."
      iex> MishkaAutomation.Evals.Sentences.unsteady(0)
      nil
  """
  @spec unsteady(non_neg_integer()) :: String.t() | nil
  def unsteady(0), do: nil

  def unsteady(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 is unsteady: it passes on some tries and not on others.}}\n* {{{$count} are unsteady: they pass on some tries and not on others.}}",
        count: count
      )

  @doc """
  How many examples a comparison left out and why, from the counts of each reason (`"edited"`,
  `"checks"`, `"tries"`, `"no_result"`, `"new"`); nil when none was.
  """
  @spec left_out(%{optional(String.t()) => non_neg_integer()}) :: String.t() | nil
  def left_out(counts) do
    reasons =
      for reason <- ~w(new edited checks tries no_result),
          count = counts[reason] || 0,
          count > 0,
          do: {count, why(reason, count)}

    case reasons do
      [] ->
        nil

      reasons ->
        gettext("Not compared: {$count} ({$why}).",
          count: Enum.sum_by(reasons, &elem(&1, 0)),
          why: Enum.map_join(reasons, ", ", &elem(&1, 1))
        )
    end
  end

  defp why("new", count), do: gettext("{$count} new since", count: count)
  defp why("edited", count), do: gettext("{$count} edited since", count: count)
  defp why("checks", count), do: gettext("{$count} checked in another way", count: count)
  defp why("tries", count), do: gettext("{$count} tried another number of times", count: count)
  defp why("no_result", count), do: gettext("{$count} with no result", count: count)

  @doc "A small number as a word that starts a sentence; a larger one as digits."
  @spec spelled(non_neg_integer()) :: String.t()
  def spelled(2), do: gettext("Two")
  def spelled(3), do: gettext("Three")
  def spelled(4), do: gettext("Four")
  def spelled(5), do: gettext("Five")
  def spelled(6), do: gettext("Six")
  def spelled(7), do: gettext("Seven")
  def spelled(8), do: gettext("Eight")
  def spelled(9), do: gettext("Nine")
  def spelled(10), do: gettext("Ten")
  def spelled(number), do: to_string(number)
end
