# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.CheckHealth do
  @moduledoc """
  How each check of a site's packs did on live runs in the last 30 days (#420), and which of them
  need a look. A check can be wrong, slow or useless too, and this is where it is told.

  `month/2` counts, from the verdicts the engine keeps (`MishkaAutomation.StepCheck`, never of a sandbox
  run) and the findings (`MishkaAutomation.Finding`). `flag/3` says what stands out, the first of:

  | Flag | When |
  |---|---|
  | `:unsteady` | the same version of it said yes and no of the same work (`MishkaAutomation.Evals.PackGates`) |
  | `:no_answer` | it gave no answer `no_answer` times or more, and in `no_answer_share` of its answers |
  | `:overruled` | of `findings` findings or more, people marked `overruled_share` as known or let them through |
  | `:costly` | asked `slow_asked` times or more, and it takes `slow_ms` on average or cost `month_cost` dollars |
  | `:never_fails` | asked `never_asked` times or more, and it never said no |

  A check that is switched off in its pack, or only written down, is not told of again for what that
  settles. Nothing is changed by itself: a person presses what it offers.

  The numbers of the table are set in the app's config:

      config :mishka_automation, MishkaAutomation.Evals.CheckHealth, never_asked: 500
  """

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.{Finding, StepCheck}
  alias MishkaAutomation.Helpers.Reads

  @days 30
  # Postgres lists at most 1,664 numbers of one read.
  @at_once 100

  @limits %{
    no_answer: 5,
    no_answer_share: 0.2,
    findings: 5,
    overruled_share: 0.5,
    slow_asked: 10,
    slow_ms: 5_000,
    month_cost: 1.0,
    never_asked: 100
  }

  @typedoc "Which check: its pack's key and its own id there."
  @type key :: {String.t(), String.t()}

  @typedoc """
  The numbers of one check: how often it was `asked`, said no of a step's first output (`failed`), was
  `repaired` in the same run, gave no answer (`unknown`), what it cost and took in all, how many
  findings it has (`found`) and how many of them a person `overruled`.
  """
  @type numbers :: %{
          asked: non_neg_integer(),
          failed: non_neg_integer(),
          repaired: non_neg_integer(),
          unknown: non_neg_integer(),
          cost: Decimal.t() | nil,
          ms: non_neg_integer(),
          found: non_neg_integer(),
          overruled: non_neg_integer()
        }

  @type flag :: :unsteady | :no_answer | :overruled | :costly | :never_fails

  @doc "How many days are counted."
  @spec days() :: pos_integer()
  def days, do: @days

  @doc "The numbers of a check that was never asked."
  @spec none() :: numbers()
  def none,
    do: %{asked: 0, failed: 0, repaired: 0, unknown: 0, cost: nil, ms: 0, found: 0, overruled: 0}

  @doc """
  The numbers of every check of `packs` on `site_id`, as the system: two queries, and two more for every
  #{@at_once} checks beyond the first. None for no check.
  """
  @spec month([Packs.t()], String.t()) :: %{key() => numbers()}
  def month(packs, site_id) do
    checks = for pack <- packs, check <- pack.checks, do: {{pack.key, check.id}, pack.key, check}
    since = DateTime.add(DateTime.utc_now(), -@days, :day)

    for some <- Enum.chunk_every(checks, @at_once),
        some = Enum.with_index(some),
        answers = answers(some, since, site_id),
        found = found(some, since, site_id),
        {{key, _pack, _check}, n} <- some,
        into: %{},
        do: {key, Map.merge(numbers(answers, n), findings(found, n))}
  end

  defp answers(checks, since, site_id) do
    keys = for {{_key, pack, _check}, _n} <- checks, uniq: true, do: pack

    aggregates =
      Enum.flat_map(checks, fn {{_key, pack, check}, n} ->
        of = of(Ash.Query.new(StepCheck), pack, check, :name)

        [
          {Reads.key(:asked, n), :count, query: of},
          {Reads.key(:failed, n), :count,
           query: Ash.Query.filter(of, status == :fail and round == 1)},
          {Reads.key(:unknown, n), :count, query: Ash.Query.filter(of, status == :no_result)},
          {Reads.key(:cost, n), :sum, query: of, field: :cost},
          {Reads.key(:ms, n), :sum, query: of, field: :ms},
          Reads.share(StepCheck, Reads.key(:repaired, n), repaired(pack, check))
        ]
      end)

    StepCheck
    |> Ash.Query.filter(
      pack in ^keys and inserted_at >= ^since and run.sandbox == false and status != :skipped
    )
    |> Ash.aggregate!(aggregates, tenant: site_id, authorize?: false)
  end

  defp repaired(pack, %{check: key, made: nil}),
    do: Ash.Expr.expr(pack == ^pack and check == ^key and repaired)

  defp repaired(pack, %{check: key, name: name}),
    do: Ash.Expr.expr(pack == ^pack and check == ^key and name == ^name and repaired)

  defp found(checks, since, site_id) do
    keys = for {{_key, pack, _check}, _n} <- checks, uniq: true, do: pack

    aggregates =
      Enum.flat_map(checks, fn {{_key, pack, check}, n} ->
        of = of(Ash.Query.new(Finding), pack, check, :check_name)

        [
          {Reads.key(:found, n), :count, query: of},
          {Reads.key(:overruled, n), :count,
           query: Ash.Query.filter(of, not is_nil(known_at) or over_why == :let_through)}
        ]
      end)

    Finding
    |> Ash.Query.filter(pack in ^keys and last_at >= ^since)
    |> Ash.aggregate!(aggregates, tenant: site_id, authorize?: false)
  end

  # A plugin's check is one of its pack by its key; those made here may share one, so they go by name.
  defp of(query, pack, %{check: key, made: nil}, _field),
    do: Ash.Query.filter(query, pack == ^pack and check == ^key)

  defp of(query, pack, %{check: key, name: name}, field),
    do:
      query
      |> Ash.Query.filter(pack == ^pack and check == ^key)
      |> Ash.Query.filter(^Ash.Expr.ref(field) == ^name)

  defp numbers(answers, n),
    do: %{
      asked: answers[Reads.key(:asked, n)],
      failed: answers[Reads.key(:failed, n)],
      repaired: answers[Reads.key(:repaired, n)] || 0,
      unknown: answers[Reads.key(:unknown, n)],
      cost: answers[Reads.key(:cost, n)],
      ms: answers[Reads.key(:ms, n)] || 0
    }

  defp findings(found, n),
    do: %{found: found[Reads.key(:found, n)], overruled: found[Reads.key(:overruled, n)]}

  @doc """
  What stands out in the `numbers` of `check`, or nil. `unsteady?` says that its answers differ on the
  same work.

      iex> alias MishkaAutomation.Evals.CheckHealth
      iex> none = %{asked: 40, failed: 2, repaired: 2, unknown: 0, cost: nil, ms: 90, found: 2, overruled: 0}
      iex> check = %{when_fails: "hold"}
      iex> CheckHealth.flag(none, check, false)
      nil
      iex> CheckHealth.flag(none, check, true)
      :unsteady
      iex> CheckHealth.flag(%{none | unknown: 12}, check, false)
      :no_answer
      iex> CheckHealth.flag(%{none | found: 14, overruled: 9}, check, false)
      :overruled
      iex> CheckHealth.flag(%{none | ms: 300_000}, check, false)
      :costly
      iex> CheckHealth.flag(%{none | asked: 388, failed: 0, found: 0}, check, false)
      :never_fails
      iex> CheckHealth.flag(%{none | found: 14, overruled: 9}, %{when_fails: "note"}, true)
      nil
  """
  @spec flag(numbers(), %{:when_fails => String.t(), optional(atom()) => term()}, boolean()) ::
          flag() | nil
  def flag(numbers, check, unsteady?) do
    limits = limits()

    stopping(numbers, check, unsteady?, limits) ||
      (costly?(numbers, limits) && :costly) ||
      (never_failed?(numbers, limits) && :never_fails) || nil
  end

  # What a check that only writes down troubles nobody with.
  defp stopping(_numbers, %{when_fails: "note"}, _unsteady?, _limits), do: nil
  defp stopping(_numbers, _check, true, _limits), do: :unsteady

  defp stopping(numbers, _check, false, limits) do
    cond do
      no_answer?(numbers, limits) -> :no_answer
      overruled?(numbers, limits) -> :overruled
      true -> nil
    end
  end

  defp never_failed?(%{asked: asked, failed: failed, found: found, unknown: unknown}, limits),
    do: asked >= limits.never_asked and failed == 0 and found == 0 and unknown == 0

  defp no_answer?(%{asked: asked, unknown: unknown}, limits),
    do: unknown >= limits.no_answer and unknown >= asked * limits.no_answer_share

  defp overruled?(%{found: found, overruled: overruled}, limits),
    do: found >= limits.findings and overruled >= found * limits.overruled_share

  defp costly?(%{asked: asked} = numbers, limits),
    do:
      asked >= limits.slow_asked and
        (numbers.ms >= asked * limits.slow_ms or spent(numbers.cost) >= limits.month_cost)

  defp spent(nil), do: 0.0
  defp spent(cost), do: Decimal.to_float(cost)

  defp limits,
    do: Map.merge(@limits, Map.new(Application.get_env(:mishka_automation, __MODULE__, [])))

  @typedoc "A check that needs a look."
  @type care :: %{pack: Packs.t(), check: Packs.check(), flag: flag(), numbers: numbers()}

  @doc """
  The checks of `packs` that need a look, by what weighs most: `month` is what `month/2` counted,
  `unsteady` the names of the checks whose answers differ, by their pack. A pack that is off is left out.
  """
  @spec care([Packs.t()], %{key() => numbers()}, %{String.t() => Enumerable.t()}) :: [care()]
  def care(packs, month, unsteady) do
    found =
      for %{off: nil} = pack <- packs,
          check <- pack.checks,
          numbers = month[{pack.key, check.id}],
          flag = flag(numbers, check, check.name in (unsteady[pack.key] || [])),
          do: %{pack: pack, check: check, flag: flag, numbers: numbers}

    Enum.sort_by(found, &{rank(&1.flag), -&1.numbers.asked})
  end

  defp rank(flag),
    do: Enum.find_index([:unsteady, :no_answer, :overruled, :costly, :never_fails], &(&1 == flag))
end
