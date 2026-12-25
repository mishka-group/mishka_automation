# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Judged do
  @moduledoc """
  The rules of an example that a judge reads (`judge.written`, #333), as a form shows and keeps them:

    * `texts/1` and `expect/3`: an example's judged rules as one text, a rule a line, and back. A rule
      keeps the kind of problem it was written for, and must pass only when the judge has proven itself on
      it;
    * `bench/1`: the judge that may read what a suite's work writes, with its records, read once;
    * `standing/2`: how far that judge may be trusted on one rule.

  An example takes at most `most/0` of them: each is a model call a try.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Evals, EvalSuite, Plugins}

  @check "judge.written"
  @job "judge"
  @most 8
  @long 300

  @typedoc "What a judge may do with a rule: its record, whether its word counts, what is missing, and the version of its reading."
  @type standing :: %{
          counts: map(),
          proven?: boolean(),
          missing: String.t() | nil,
          version: String.t() | nil
        }

  @doc "The most judged rules of one example."
  @spec most() :: pos_integer()
  def most, do: @most

  @doc "The key of the check that reads a rule in a person's words."
  @spec check() :: String.t()
  def check, do: @check

  @doc "The model job whose model reads such rules (`MishkaAutomation.ModelJob`)."
  @spec job() :: String.t()
  def job, do: @job

  @doc "Whether that check is installed."
  @spec installed?() :: boolean()
  def installed?, do: match?({:ok, _grader}, Plugins.fetch(:checks, @check))

  @doc """
  The judged rules of an example's `expect`.

      iex> MishkaAutomation.Evals.Judged.texts([
      ...>   %{"check" => "rule.value", "options" => %{}},
      ...>   %{"check" => "judge.written", "options" => %{"rule" => "It is kind"}}])
      ["It is kind"]
  """
  @spec texts([map()] | nil) :: [String.t()]
  def texts(expect),
    do: for(%{"check" => @check, "options" => %{"rule" => rule}} <- expect || [], do: rule)

  @doc "The checks of `text`, a rule a line, or what is wrong with it. `before` is what the example expected."
  @spec expect(String.t() | nil, [map()] | nil, (String.t() -> boolean())) ::
          {:ok, [map()]} | {:error, String.t()}
  def expect(text, before, must?) do
    rules =
      for line <- String.split(text || "", "\n"),
          line = String.trim(line),
          line != "",
          uniq: true,
          do: line

    problems =
      for %{"check" => @check, "options" => %{"rule" => rule} = options} <- before || [],
          into: %{},
          do: {rule, options["problem"]}

    cond do
      rules == [] ->
        {:error, gettext("Write the rules for the judge, one a line.")}

      length(rules) > @most ->
        {:error, too_many()}

      long = Enum.find(rules, &(String.length(&1) > @long)) ->
        {:error,
         gettext("A rule has at most {$most} letters: \"{$rule}…\"",
           most: @long,
           rule: String.slice(long, 0, 40)
         )}

      true ->
        {:ok, Enum.map(rules, &rule(&1, problems[&1], must?.(&1)))}
    end
  end

  @doc "What refuses an example with more judged rules than one may have."
  @spec too_many() :: String.t()
  def too_many, do: gettext("A judge reads at most {$most} rules of one case.", most: @most)

  @doc "A judged rule as an example's `expect` keeps it, with the kind of `problem` it was written for."
  @spec rule(String.t(), String.t() | nil, boolean()) :: map()
  def rule(rule, problem, must \\ false) do
    options = if problem, do: %{"rule" => rule, "problem" => problem}, else: %{"rule" => rule}
    %{"check" => @check, "options" => options, "must" => must}
  end

  @doc """
  Whether `rule` only repeats the `problem` it is for: a judge would then ask of a good answer what was
  wrong with the bad one.

      iex> MishkaAutomation.Evals.Judged.same?("mentions  Flowers.", "Mentions flowers")
      true
      iex> MishkaAutomation.Evals.Judged.same?("It does not mention flowers", "Mentions flowers")
      false
      iex> MishkaAutomation.Evals.Judged.same?("It is kind", nil)
      false
  """
  @spec same?(String.t(), String.t() | nil) :: boolean()
  def same?(rule, problem), do: bare(rule) == bare(problem || "")

  defp bare(text),
    do: text |> String.downcase() |> String.split(~r/[\s\p{P}]+/u, trim: true)

  @doc "The judge of what `suite` tests, with its records, or nil when no judge is installed or its work cannot be read now."
  @spec bench(EvalSuite.t()) :: map() | nil
  def bench(suite) do
    with {:ok, grader} <- Plugins.fetch(:checks, @check),
         {:ok, subject} <- Plugins.fetch(:eval_subjects, suite.subject),
         {:ok, state} <- rehearsed(subject, suite) do
      context = %{
        site_id: suite.site_id,
        suite_id: suite.id,
        writers: Evals.writers(subject, state)
      }

      %{grader: grader, prepared: grader.prepare(context)}
    else
      _none -> nil
    end
  end

  defp rehearsed(subject, suite) do
    case function_exported?(subject, :rehearsed, 2) do
      true -> subject.rehearsed(suite, %{})
      false -> {:ok, nil}
    end
  end

  @doc "The judge `site_id` has now, with its records, whoever wrote what it reads; nil without the check."
  @spec judge(String.t()) :: map() | nil
  def judge(site_id) do
    case Plugins.fetch(:checks, @check) do
      {:ok, grader} ->
        %{grader: grader, prepared: grader.prepare(%{site_id: site_id, writers: []})}

      :error ->
        nil
    end
  end

  @doc "How far the judge of `bench` may be trusted on `rule`; nil without one."
  @spec standing(map() | nil, String.t()) :: standing() | nil
  def standing(nil, _rule), do: nil
  def standing(%{grader: grader, prepared: prepared}, rule), do: grader.standing(rule, prepared)

  @doc "Whether the judge of `bench` may stop something with `rule`."
  @spec proven?(map() | nil, String.t()) :: boolean()
  def proven?(bench, rule), do: match?(%{proven?: true}, standing(bench, rule))
end
