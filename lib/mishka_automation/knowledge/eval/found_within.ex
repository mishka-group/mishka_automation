# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Eval.FoundWithin do
  @moduledoc """
  The check of a question (`knowledge.found_within`, a `MishkaAutomation.Evals.Grader`): it passes
  when any of the expected notes or records (`any_of`) is among the first `within` hits, 3 unless
  named.

  Its measure is the place of the best expected hit. Its evidence holds that `rank`, the `ranks` of
  every expected one, the titles that came `above` it (or came instead, when it did not come back),
  its own `title`, the `memory` it asked, and the ranks by `words` alone and `unranked` when the outcome has them, which
  `MishkaAutomation.Knowledge.Eval.Ranks` adds up.
  """

  use MishkaAutomation.Evals.Grader,
    key: "knowledge.found_within",
    label: "Found in time",
    summary: "An expected note is among the first results.",
    settings: MishkaAutomation.Knowledge.Eval.FoundWithin.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Verdict
  alias MishkaAutomation.Knowledge.Eval

  @shown 3

  @doc """
  What a question's example expects: any of `any_of` (maps of `note_id`, `record_id`, `item_id`,
  `title`, `address` or `slug`) among the first `within`.
  """
  @spec expect([map()], pos_integer()) :: map()
  def expect(any_of, within) do
    named =
      Enum.map(any_of, fn wanted ->
        wanted
        |> Map.new(fn {key, value} -> {to_string(key), value} end)
        |> Map.take(Eval.matched())
      end)

    %{"check" => "knowledge.found_within", "options" => %{"any_of" => named, "within" => within}}
  end

  @impl true
  def grade(%{data: %{"hits" => hits} = data}, options, context) do
    ranks = Eval.ranks(hits, options.any_of)
    rank = Eval.best(ranks)
    words = data["words"] && Eval.ranks(data["words"], options.any_of)

    opts = [
      measure: rank,
      evidence: %{
        rank: rank,
        ranks: ranks,
        within: options.within,
        title: rank && Enum.at(hits, rank - 1)["title"],
        above: above(hits, rank),
        memory: context.example.input["memory_id"],
        words: words,
        words_rank: words && Eval.best(words),
        unranked: data["unranked"] && Eval.ranks(data["unranked"], options.any_of)
      }
    ]

    case is_integer(rank) and rank <= options.within do
      true -> Verdict.pass(came(opts[:evidence]), opts)
      false -> Verdict.fail(came(opts[:evidence]), opts)
    end
  end

  # The titles above the expected one, or the first ones when it did not come back.
  defp above(hits, rank),
    do: hits |> Enum.take((rank && rank - 1) || @shown) |> Enum.map(& &1["title"])

  defp came(%{rank: nil}), do: gettext("Its note did not come back in the first ten hits.")
  defp came(%{rank: 1, title: title}), do: gettext("{$title} came first.", title: title)

  defp came(%{rank: rank, title: title}),
    do: gettext("{$title} came at {$rank}.", title: title, rank: rank)

  @impl true
  def short(%{evidence: %{"rank" => rank}}) when is_integer(rank),
    do: gettext("at {$rank}", rank: rank)

  def short(%{status: :fail}), do: gettext("not found")
  def short(_verdict), do: nil

  @impl true
  def expects(options),
    do: gettext("An expected note is in the first {$n} results", n: options.within)
end

defmodule MishkaAutomation.Knowledge.Eval.FoundWithin.Options do
  @moduledoc """
  The options of `MishkaAutomation.Knowledge.Eval.FoundWithin`: `any_of`, the notes or records of
  which one must come back, each a map of `note_id`, `record_id`, `item_id`, `title`, `address` or
  `slug`, and `within`, the places it must come in.
  """

  use GuardedStruct

  guardedstruct do
    field :any_of, list(map()), enforce: true, derives: "validate(list, not_empty)"
    field :within, integer(), default: 3, derives: "validate(integer, min_len=1, max_len=10)"
  end
end
