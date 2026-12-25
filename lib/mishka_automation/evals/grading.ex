# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Grading do
  @moduledoc """
  How a check is asked (#328), the same for an example of a suite (`MishkaAutomation.Evals.Runner`)
  and for a live step (`MishkaAutomation.Engine.StepChecks`, #336): the check is made ready once
  (`ready/1`), then reads an outcome (`verdict/4`). A check that is gone, cannot read its options,
  raises or answers something else gives "no result" with a sentence that names it, and is logged
  as a plugin that failed (`MishkaAutomation.Helpers.Chain`).

  A check that asks a model (`paid?/1`) makes ready, once for a run or a step, which model may judge
  (`prepared/2`, `c:MishkaAutomation.Evals.Grader.prepare/1`), and says the most one reading may cost
  (`worst/1`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Evals.{Grader, Verdict}
  alias MishkaAutomation.{Events, Plugins}
  alias MishkaAutomation.Helpers.Chain

  @typedoc "A check made ready: its grader (nil when it cannot be asked, `said` tells why), options and version."
  @type t :: %{
          required(:key) => String.t(),
          required(:must) => boolean(),
          required(:given) => map(),
          required(:grader) => module() | nil,
          required(:version) => String.t(),
          required(:options) => struct() | map() | nil,
          required(:prepared) => term(),
          optional(:said) => String.t()
        }

  @doc """
  What each check named in `expected` prepared for `context.site_id`, by its key: once each, however
  many examples have it. `context.writers` are the ids of the models that wrote what is graded.
  """
  @spec prepared([%{required(:check) => String.t(), optional(atom()) => term()}], map()) ::
          %{optional(String.t()) => term()}
  def prepared(expected, context) do
    for key <- expected |> Enum.map(& &1.check) |> Enum.uniq(),
        {:ok, grader} <- [Plugins.fetch(:checks, key)],
        function_exported?(grader, :prepare, 1),
        ask = fn -> {:ready, grader.prepare(context)} end,
        {:ok, {:ready, prepared}} <-
          [Chain.attempt(Events.checks(), grader, ask, &match?({:ready, _prepared}, &1))],
        into: %{},
        do: {key, prepared}
  end

  @doc "The check `expected` names (`check`, `options`, `must`), ready to be asked, with what it `prepared`."
  @spec ready(
          %{
            required(:check) => String.t(),
            required(:options) => map(),
            optional(atom()) => term()
          },
          map()
        ) :: t()
  def ready(%{check: key, options: given} = expected, prepared \\ %{}) do
    check = %{
      key: key,
      must: Map.get(expected, :must, false),
      given: given,
      grader: nil,
      version: "none",
      options: nil,
      prepared: prepared[key]
    }

    with {:ok, grader} <- Plugins.fetch(:checks, key),
         build = fn -> built(grader, given, prepared[key]) end,
         {:ok, {:ok, options, version}} <-
           Chain.attempt(Events.checks(), grader, build, &built?/1) do
      %{check | grader: grader, options: options, version: version}
    else
      :error ->
        Map.put(check, :said, gettext_noop("The check {$check} is not installed now."))

      :failed ->
        Map.put(check, :said, gettext_noop("The check {$check} failed."))

      {:ok, {:error, _errors}} ->
        Map.put(check, :said, gettext_noop("The check {$check} cannot read its options."))
    end
  end

  defp built(grader, given, prepared) do
    with {:ok, options} <- Grader.options(grader, given),
         do: {:ok, options, Grader.version(grader, options, prepared)}
  end

  defp built?({:ok, _options, version}), do: is_binary(version) and version != ""
  defp built?({:error, _errors}), do: true
  defp built?(_other), do: false

  @doc "Whether reading an outcome by `check` costs a model call."
  @spec paid?(t()) :: boolean()
  def paid?(%{grader: nil}), do: false
  def paid?(%{grader: grader}), do: Plugins.values(grader).cost == :model

  @doc "The most one reading of an outcome by all of `checks` may cost, in US dollars."
  @spec worst([t()]) :: Decimal.t()
  def worst(checks) do
    for %{grader: grader} = check <- checks,
        paid?(check),
        function_exported?(grader, :worst, 2),
        reduce: Decimal.new(0),
        do: (sum -> Decimal.add(sum, grader.worst(check.options, %{prepared: check.prepared})))
  end

  @doc "The models whose price nobody knows that the checks of `prepared/2` ask, each once."
  @spec unpriced(%{optional(String.t()) => term()}) :: [String.t()]
  def unpriced(prepared) do
    for {key, ready} <- prepared,
        {:ok, grader} <- [Plugins.fetch(:checks, key)],
        function_exported?(grader, :unpriced, 1),
        model <- grader.unpriced(ready),
        uniq: true,
        do: model
  end

  @doc "The verdict of a `check` that asks a model, when a rule of plain code failed the outcome already."
  @spec spared(t(), pos_integer()) :: Verdict.t()
  def spared(check, try) do
    gettext_noop("Not asked: a rule failed already.")
    |> said([])
    |> Verdict.skipped()
    |> stamped(check, try, Grader.source(check.grader), 0)
  end

  @doc "What `check` says of the outcome `data`, handed `context`, as its try `try`."
  @spec verdict(t(), map(), map(), pos_integer()) :: Verdict.t()
  def verdict(%{grader: nil} = check, _data, _context, try),
    do: stamped(Verdict.no_result(said(check.said, check: check.key)), check, try, :code, 0)

  def verdict(%{grader: grader} = check, data, context, try) do
    started = System.monotonic_time(:millisecond)
    context = Map.put(context, :prepared, check.prepared)

    grade = fn ->
      %{data: data}
      |> grader.grade(check.options, context)
      |> Verdict.stamped(stamp(check, try, Grader.source(grader), since(started)))
    end

    case Chain.attempt(Events.checks(), grader, grade, &match?({:ok, _verdict}, &1)) do
      {:ok, {:ok, verdict}} ->
        verdict

      :failed ->
        stamped(Verdict.no_result(broke(grader)), check, try, :code, since(started))
    end
  end

  @doc "The verdict `check` never gave, for the reason `sentence`: it was not asked, or not in time."
  @spec unanswered(map(), String.t(), pos_integer(), non_neg_integer()) :: Verdict.t()
  def unanswered(check, sentence, try, ms),
    do: stamped(Verdict.no_result(sentence), check, try, :code, ms)

  @doc "What says that `module` failed, as a verdict keeps it."
  @spec broke(module()) :: String.t()
  def broke(module), do: said(gettext_noop("{$module} failed."), module: inspect(module))

  defp stamped(answer, check, try, source, ms) do
    {:ok, verdict} = Verdict.stamped(answer, stamp(check, try, source, ms))
    verdict
  end

  defp stamp(check, try, source, ms),
    do: %{
      check: check.key,
      check_version: check.version,
      must: check.must,
      source: source,
      try: try,
      ms: ms
    }

  defp since(started), do: System.monotonic_time(:millisecond) - started

  # Kept as data, so formatted with no bidi marks (`MishkaCmsCore.Localized.plain/3`).
  defp said(sentence, bindings), do: plain("default", sentence, bindings)
end
