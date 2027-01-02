# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Eval do
  @moduledoc """
  Knowledge's eval suite (#242, `docs/knowledge.md`, "Accuracy"): a set of questions, each with
  the notes or records that must come back, that says how often search finds the right one. It
  needs no AI key: with no embedder its questions are searched by words; with one, each is
  searched by words and by words and meaning, and the run keeps both, so a person sees what
  meaning adds.

  It runs on the generic runner (`MishkaAutomation.Evals`, #328) and comes through the door an
  extension's suite would, one module a slot:

  | Slot | Module | What it does |
  |---|---|---|
  | Subject | `MishkaAutomation.Knowledge.Eval.Subject` (`knowledge.search`) | searches a question as the suite's reader |
  | Source | `MishkaAutomation.Knowledge.Eval.Source` (`knowledge.shipped`) | the questions plugins ship on `"knowledge:eval:cases"` |
  | Grader | `MishkaAutomation.Knowledge.Eval.FoundWithin` (`knowledge.found_within`) | an expected one is among the first hits |
  | Report | `MishkaAutomation.Knowledge.Eval.Ranks` (`knowledge.ranks`) | recall at 3 and 10, the mean reciprocal rank, words beside meaning, by memory |
  | Gate | `MishkaAutomation.Knowledge.Eval.SpaceGate` (`knowledge.space`) | a new embedding space goes live only when its run reaches the bar |

  This module is Knowledge's side of the door: the asks its jobs make, and the numbers of a
  ranking as pure functions.

  ## When it runs

  On Run it now (`MishkaAutomation.EvalSuite :ask`); after the memories gained the suite's
  `after_changes` notes (`noted/1`, called by the index job once a note's new pieces are kept);
  before a new embedding space goes live, on that space (`gate/1`: the swap waits for a passing
  run when the suite stops a space on a failure, and a failing run holds it); after a new model
  went live with no run on it; when the search settings changed since the last run
  (`settings_key/0`, checked as a node starts); and each night. An asked run starts after
  `MishkaAutomation.Evals.settings/0`'s `debounce_seconds`, so a burst of notes is one run, and one
  runs at a time: one asked while another runs starts after it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{EvalRun, Evals, EvalSuite, Events, KnowledgeSpace, Plugins}
  alias MishkaAutomation.Knowledge.Index

  @subject "knowledge.search"
  @span [:mishka_cms, :automation_knowledge, :eval]
  @matched ~w(note_id record_id item_id title address slug)

  @doc "The key of Knowledge's subject, the `subject` of its suite."
  @spec subject() :: String.t()
  def subject, do: @subject

  @doc "The span of one run of the suite."
  @spec span_event() :: [atom()]
  def span_event, do: @span

  @doc "Where a plugin ships its cases: `\"knowledge:eval:cases\"`."
  @spec cases_event() :: String.t()
  def cases_event, do: Events.knowledge_eval_cases()

  @doc """
  The key of the search settings in force: the chunker and its sizes
  (`MishkaAutomation.Knowledge.Index.settings/0`) and the retrievers installed. A suite whose
  last run read with another key runs again.
  """
  @spec settings_key() :: String.t()
  def settings_key do
    index = Index.settings()

    [
      index.chunker,
      Map.from_struct(index.sizes),
      Enum.map(Plugins.all(:knowledge_retrievers), &Plugins.key/1)
    ]
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
    |> binary_part(0, 32)
  end

  ## The suite and its asks

  @doc """
  The Knowledge suite of `site_id`, made the first time it is asked for, with its first settings:
  its name, what it proves, and that a failure keeps a new embedding space from going live.
  """
  @spec suite(String.t()) :: {:ok, EvalSuite.t()} | {:error, term()} | :error
  def suite(site_id), do: Evals.suite(@subject, site_id)

  @doc "The Knowledge suite of `site_id` as `actor` reads it (`MishkaAutomation.Evals.read_suite/3`)."
  @spec read_suite(map(), String.t()) :: EvalSuite.t() | nil
  def read_suite(actor, site_id), do: Evals.read_suite(actor, @subject, site_id)

  @doc """
  The newest finished run of `site_id`'s Knowledge suite as `actor` reads it: what Knowledge's
  "Evals: n of m pass" button says. `{:ok, nil}` before it ran, or when `actor` may not read it.
  One read.
  """
  @spec last_run(map(), String.t() | nil) :: {:ok, EvalRun.t() | nil}
  def last_run(actor, site_id), do: Evals.last_run(actor, @subject, site_id)

  @doc """
  Counts one note `site_id`'s memories gained, and queues the suite's run once they reach its
  `after_changes` (`MishkaAutomation.Evals.changed/2`). One update, and nothing on a site with no
  suite.
  """
  @spec noted(String.t()) :: :ok
  def noted(site_id), do: Evals.changed(@subject, site_id)

  @doc """
  Asks a run of `site_id`'s Knowledge suite for `why` (`"hand"`, `"space"`, `"model"`...), on the
  embedding space `space_id` when given (`MishkaAutomation.Evals.ask/4`).
  """
  @spec ask(String.t(), String.t(), String.t() | nil) :: :ok
  def ask(site_id, why, space_id \\ nil),
    do: Evals.ask(@subject, site_id, why, space_id && %{"space_id" => space_id})

  @doc """
  Whether `space`, a whole space that builds beside the live one, may go live as far as the
  site's Knowledge suite says: `:go` when the suite does not stop a space on a failure, has no
  case, or passed a run on this space; else `{:held, sentence}`, and a run on the space is
  asked when none passed (so the swap waits for it, and a failing space is tried again at the
  next sweep). A run that was stopped or ended early never opened the gate, so it does not count.
  Two reads.
  """
  @spec gate(KnowledgeSpace.t()) :: :go | {:held, String.t()}
  def gate(%KnowledgeSpace{} = space) do
    with %EvalSuite{stops: :space, cases_count: count} = suite when count > 0 <-
           system_suite(space.site_id),
         nil <- passed_on(suite, space) do
      ask(space.site_id, "space", space.id)

      {:held, gettext("It waits for its eval suite to run on it.")}
    else
      _go -> :go
    end
  end

  defp system_suite(site_id) do
    EvalSuite
    |> Ash.Query.filter(subject == ^@subject and kind == :part)
    |> Ash.Query.load(:cases_count)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp passed_on(suite, space) do
    EvalRun
    |> Ash.Query.filter(
      suite_id == ^suite.id and state == :done and
        fragment("(?->'knowledge.space'->>'said')", gates) == "open" and
        fragment("(?->>'space_id')", asked_for) == ^space.id
    )
    |> Ash.Query.select([:id])
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: space.site_id, authorize?: false)
  end

  @doc """
  After `space` went live with no gate in front of it (a suite that stops nothing, or no suite):
  asks a run on the new model unless one ran on it.
  """
  @spec went_live(KnowledgeSpace.t()) :: :ok
  def went_live(space) do
    with %EvalSuite{cases_count: count} = suite when count > 0 <- system_suite(space.site_id),
         nil <- passed_on(suite, space) do
      ask(space.site_id, "model")
    else
      _ran -> :ok
    end
  end

  ## The numbers

  @doc """
  The share of `expected` ranks (each a hit's place from 1, or nil when it did not come back)
  that are within the first `k`.

      iex> MishkaAutomation.Knowledge.Eval.recall([1, 5, nil], 3)
      0.3333
      iex> MishkaAutomation.Knowledge.Eval.recall([], 3)
      0.0
  """
  @spec recall([pos_integer() | nil], pos_integer()) :: float()
  def recall([], _k), do: 0.0

  def recall(ranks, k),
    do: Float.round(Enum.count(ranks, &(is_integer(&1) and &1 <= k)) / length(ranks), 4)

  @doc """
  The reciprocal rank of the best of `ranks`: 1 for a first hit, 0.5 for a second, 0 when none
  came back.

      iex> MishkaAutomation.Knowledge.Eval.reciprocal_rank([4, 2, nil])
      0.5
      iex> MishkaAutomation.Knowledge.Eval.reciprocal_rank([nil])
      0.0
  """
  @spec reciprocal_rank([pos_integer() | nil]) :: float()
  def reciprocal_rank(ranks) do
    case best(ranks) do
      nil -> 0.0
      rank -> 1 / rank
    end
  end

  @doc "The best of `ranks`, or nil when none came back."
  @spec best([pos_integer() | nil]) :: pos_integer() | nil
  def best(ranks), do: ranks |> Enum.filter(&is_integer/1) |> Enum.min(fn -> nil end)

  @doc """
  The numbers of `cases`, each `%{ranks: [rank | nil], passed: boolean}` and, when it passed in
  the run before and does not now, `worse: true`: how many, how many pass and got worse, the mean
  of their recall at 3 and at 10, and the mean reciprocal rank.

      iex> MishkaAutomation.Knowledge.Eval.numbers([
      ...>   %{ranks: [1], passed: true, worse: false},
      ...>   %{ranks: [5], passed: false, worse: true}
      ...> ])
      %{cases: 2, passing: 1, worse: 1, recall_3: 0.5, recall_10: 1.0, mrr: 0.6}
  """
  @spec numbers([map()]) :: map()
  def numbers([]), do: %{cases: 0, passing: 0, worse: 0, recall_3: 0.0, recall_10: 0.0, mrr: 0.0}

  def numbers(cases) do
    n = length(cases)

    %{
      cases: n,
      passing: Enum.count(cases, & &1.passed),
      worse: Enum.count(cases, &Map.get(&1, :worse, false)),
      recall_3: mean(cases, &recall(&1.ranks, 3)),
      recall_10: mean(cases, &recall(&1.ranks, 10)),
      mrr: mean(cases, &reciprocal_rank(&1.ranks))
    }
  end

  defp mean(cases, fun), do: Float.round(Enum.sum_by(cases, fun) / length(cases), 4)

  @doc """
  The place (from 1) of each of `expect` among `hits`, each a map with text keys as an outcome
  keeps it, or nil for one that did not come back. A hit is an expected one when it has the same `note_id`, `record_id`, `item_id`, `title` or
  `address`, or its address ends with the `slug`.
  """
  @spec ranks([map()], [map()]) :: [pos_integer() | nil]
  def ranks(hits, expect) do
    numbered = Enum.with_index(hits, 1)
    Enum.map(expect, &place(numbered, &1))
  end

  defp place(numbered, wanted),
    do: Enum.find_value(numbered, fn {hit, place} -> hit?(hit, wanted) && place end)

  # A note whose words another note of its memory keeps for both is found by that one's hit.
  defp hit?(hit, wanted) do
    places = [hit | hit["also"] || []]

    Enum.any?(wanted, fn {key, value} ->
      Enum.any?(places, &matches?(&1, to_string(key), value))
    end)
  end

  defp matches?(_hit, _key, value) when value in [nil, ""], do: false
  defp matches?(hit, "slug", slug), do: slug(hit["address"]) == to_string(slug)
  defp matches?(hit, key, value) when key in @matched, do: hit[key] == value
  defp matches?(_hit, _key, _value), do: false

  defp slug(nil), do: nil

  defp slug(address) do
    address
    |> URI.parse()
    |> Map.get(:path)
    |> to_string()
    |> String.trim_trailing("/")
    |> String.split("/")
    |> List.last()
  end

  @doc "The names an expected note or record is matched by."
  @spec matched() :: [String.t()]
  def matched, do: @matched
end
