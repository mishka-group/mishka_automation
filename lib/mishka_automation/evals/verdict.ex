# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Verdict do
  @moduledoc """
  What one check says about one outcome (#328): the only shape a grader answers in, whether it
  reads an example of a suite or, later, a live step.

  | Field | What it holds | Who fills it |
  |---|---|---|
  | `check` | the grader's key, `"content.title_length"` | the runner |
  | `check_version` | the grader's version, which changes when it would judge differently | the runner |
  | `status` | `:pass`, `:fail`, `:no_result` (it could not be judged) or `:skipped` (it is not for this outcome) | the grader |
  | `reason` | one sentence a person reads | the grader |
  | `evidence` | what was expected and found, small, its keys text | the grader |
  | `measure` | the grader's own number, when it has one | the grader |
  | `source` | `:code`, `:judge` (a model) or `:person` | the runner |
  | `cost`, `ms` | what it cost and how long it took | the grader, the runner |
  | `must` | whether the example says this check must pass | the runner |
  | `counts` | whether it passes or fails the example; false for a judge with no record yet (#333) | the grader |
  | `try` | which try of the example it reads, from 1 | the runner |

  A grader answers with `pass/2`, `fail/2`, `no_result/2` or `skipped/2`:

      Verdict.fail("The title has 71 characters and the rule is 60.",
        evidence: %{found: 71, limit: 60}
      )

  "No result" is never a failure: an outage, an answer that cannot be read or a grader that broke
  says nothing about the work, so it is shown and left out of the counts.
  """

  use GuardedStruct

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Evals.Kept

  @statuses [:pass, :fail, :no_result, :skipped]
  @sources [:code, :judge, :person]
  @reason 500
  # The marks a translated sentence puts around its values: a kept one is data, without them.
  @isolates ["\u2066", "\u2067", "\u2068", "\u2069"]

  guardedstruct do
    field :check, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=120)"

    field :check_version, String.t(),
      enforce: true,
      derives: "validate(string, not_empty, max_len=120)"

    field :status, atom(),
      enforce: true,
      derives: "validate(enum=Atom[pass::fail::no_result::skipped])"

    field :reason, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=500)"
    dynamic_field :evidence
    field :measure, float()
    field :source, atom(), default: :code, derives: "validate(enum=Atom[code::judge::person])"
    field :cost, struct()
    field :ms, integer()
    field :must, boolean(), default: false, derives: "validate(boolean)"
    field :counts, boolean(), default: true, derives: "validate(boolean)"
    field :try, integer(), default: 1, derives: "validate(integer, min_len=1)"
  end

  @typedoc "What a grader answers: its status, its sentence, and what it found."
  @type answer :: %{
          required(:status) => :pass | :fail | :no_result | :skipped,
          required(:reason) => String.t(),
          optional(:evidence) => map(),
          optional(:measure) => number() | nil,
          optional(:counts) => boolean(),
          optional(:cost) => Decimal.t() | number() | nil
        }

  @doc """
  A cost in US dollars as it is kept, from a `Decimal` or a number: the `cost` of a model's answer
  (`MishkaAutomation.AI.Call.Answer`) is a number. Anything else stays what it is.
  """
  @spec dollars(term()) :: term()
  def dollars(cost) when is_integer(cost), do: Decimal.new(cost)
  def dollars(cost) when is_float(cost), do: Decimal.from_float(cost)
  def dollars(cost), do: cost

  @doc "The outcome does what the check asks: `opts` are `evidence:`, `measure:`, `cost:` and `counts:`."
  @spec pass(String.t(), keyword()) :: answer()
  def pass(reason, opts \\ []), do: answer(:pass, reason, opts)

  @doc "The outcome does not do what the check asks."
  @spec fail(String.t(), keyword()) :: answer()
  def fail(reason, opts \\ []), do: answer(:fail, reason, opts)

  @doc "The check could not be answered, which says nothing about the outcome."
  @spec no_result(String.t(), keyword()) :: answer()
  def no_result(reason, opts \\ []), do: answer(:no_result, reason, opts)

  @doc "The check is not for this outcome (a language it does not read)."
  @spec skipped(String.t(), keyword()) :: answer()
  def skipped(reason, opts \\ []), do: answer(:skipped, reason, opts)

  defp answer(status, reason, opts),
    do: opts |> Map.new() |> Map.merge(%{status: status, reason: reason})

  @doc """
  The verdict of a grader's `answer`, stamped with who gave it (`check`, `check_version`,
  `source`, `must`, `try`, `ms`): `:error` when the answer is not one. A secret in its sentence or its
  evidence is hidden by the rule run records follow (`MishkaAutomation.Engine.Lines.received/1`),
  a long sentence is cut, and evidence past `MishkaAutomation.Evals.Kept`'s limit too.
  """
  @spec stamped(term(), map()) :: {:ok, t()} | :error
  def stamped(%{status: status, reason: reason} = answer, stamp)
      when status in @statuses and is_binary(reason) do
    {evidence, _cut?} = answer |> Map.get(:evidence, %{}) |> Kept.data()

    stamp
    |> Map.merge(%{
      status: status,
      reason:
        reason
        |> String.replace(@isolates, "")
        |> Lines.received_text()
        |> String.slice(0, @reason),
      evidence: evidence,
      measure: number(Map.get(answer, :measure)),
      counts: Map.get(answer, :counts, true) != false,
      cost: dollars(Map.get(answer, :cost))
    })
    |> Map.reject(fn {_field, value} -> is_nil(value) end)
    |> builder()
    |> case do
      {:ok, verdict} -> {:ok, verdict}
      {:error, _errors} -> :error
    end
  end

  def stamped(_answer, _stamp), do: :error

  defp number(value) when is_number(value), do: value / 1
  defp number(_value), do: nil

  @doc "The verdict as a result's row keeps it: a map with text keys."
  @spec dump(t()) :: map()
  def dump(%{check: _check, status: _status} = verdict) do
    verdict
    |> Map.from_struct()
    |> Map.new(fn
      {:cost, %Decimal{} = cost} -> {"cost", Decimal.to_string(cost, :normal)}
      {field, value} when field in [:status, :source] -> {to_string(field), to_string(value)}
      {field, value} -> {to_string(field), value}
    end)
  end

  @doc "The verdict a result's row keeps."
  @spec load(map()) :: t()
  def load(%{"check" => check, "status" => status} = kept) do
    struct(__MODULE__,
      check: check,
      check_version: kept["check_version"],
      status: Enum.find(@statuses, :no_result, &(to_string(&1) == status)),
      reason: kept["reason"],
      evidence: kept["evidence"] || %{},
      measure: kept["measure"],
      source: Enum.find(@sources, :code, &(to_string(&1) == kept["source"])),
      cost: kept["cost"] && Decimal.new(kept["cost"]),
      ms: kept["ms"],
      must: kept["must"] == true,
      counts: kept["counts"] != false,
      try: kept["try"] || 1
    )
  end

  @doc """
  The verdict that decided an example, out of all those of its tries as its row keeps them: the
  first that failed, else the first with no result, else the first; nil when it has none. Only those
  that count are asked (`counting/1`).
  """
  @spec deciding([map()] | nil) :: t() | nil
  def deciding(kept) do
    verdicts = Enum.map(kept || [], &load/1)
    counting = counting(verdicts)

    Enum.find(counting, &(&1.status == :fail)) ||
      Enum.find(counting, &(&1.status == :no_result)) ||
      Enum.find(counting ++ verdicts, &(&1.status == :pass)) || List.first(verdicts)
  end

  @doc """
  The verdicts that say how an example did: those of the checks that `must` pass and of the rules a
  judge reads, which count together, or all of them when none must. So a rule of code beside one that
  must pass is only told, and an example whose one check says nothing of it is still judged by that
  check. One that does not count (`counts?/1`) is never among them.

      iex> alias MishkaAutomation.Evals.Verdict
      iex> Verdict.counting([%{status: :pass, must: true}, %{status: :fail, must: false}])
      [%{status: :pass, must: true}]
      iex> Verdict.counting([%{status: :fail, must: false}])
      [%{status: :fail, must: false}]
  """
  @spec counting([verdict]) :: [verdict] when verdict: map()
  def counting(verdicts) do
    said = Enum.filter(verdicts, &counts?/1)

    if Enum.any?(said, &must?/1),
      do: Enum.filter(said, &(must?(&1) or Map.get(&1, :source) == :judge)),
      else: said
  end

  defp must?(verdict), do: Map.get(verdict, :must) == true

  @doc "Whether a verdict may pass or fail an example: not that of a judge with no record yet."
  @spec counts?(map()) :: boolean()
  def counts?(verdict), do: Map.get(verdict, :counts, true) != false
end
