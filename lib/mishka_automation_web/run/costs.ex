# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Run.Costs do
  @moduledoc """
  How the pages say what a run, a step or a workflow's run cost (#266), from sums they already
  loaded: `MishkaAutomation.Run`'s and `MishkaAutomation.StepRun`'s aggregates (`cost`,
  `model_calls`, `unpriced_calls`), a workflow's `run_costs` and a step's sums
  (`MishkaAutomation.Spend.Page.step/5`). No query here.

  A cost is never shown as free when it is not known: calls to a model with no known price read
  "no price", or "$0.03+" when only some of them have none, with a title that says so; an amount
  that rounds to nothing reads "<$0.01" (`MishkaAutomation.Spend.Words`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Spend.Gate
  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomation.Spend.Words
  alias MishkaCmsCore.Localized

  @cent Decimal.new("0.01")

  @typedoc "What was spent: its cost and how many of its calls have no known price."
  @type spent :: %{
          required(:cost) => Decimal.t(),
          required(:unpriced_calls) => non_neg_integer(),
          optional(atom()) => term()
        }

  @doc """
  What `spent` cost, with `places` decimals (2 unless given):

      iex> alias MishkaAutomationWeb.Run.Costs
      iex> Costs.text(%{cost: Decimal.new("0.034"), unpriced_calls: 0}, 3)
      "$0.034"
      iex> Costs.text(%{cost: Decimal.new("0.0004"), unpriced_calls: 0})
      "<$0.01"
      iex> Costs.text(%{cost: Decimal.new("0.03"), unpriced_calls: 2})
      "$0.03+"
  """
  @spec text(spent(), pos_integer()) :: String.t()
  def text(spent, places \\ 2)

  def text(%{cost: cost, unpriced_calls: unpriced}, places),
    do: Words.cost(cost, unpriced, places)

  @doc """
  What `spent` cost inside a sentence: "cost $0.034", or that it is not known.
  """
  @spec cost_words(spent()) :: String.t()
  def cost_words(spent) do
    case unknown?(spent) do
      true -> gettext("its cost is not known")
      false -> gettext("cost {$cost}", cost: text(spent, 3))
    end
  end

  defp unknown?(%{cost: cost, unpriced_calls: unpriced}), do: Words.unknown?(cost, unpriced)

  @doc "What a cost says on hover when some of its calls have no known price; nil when all have one."
  @spec title(spent()) :: String.t() | nil
  def title(%{unpriced_calls: unpriced}), do: Words.title(unpriced)

  @doc """
  What one run of a workflow costs: the average of its last 20 finished runs outside the sandbox
  (`run_costs`), as `text/2` says it, "n/a" before one finished.

      iex> MishkaAutomationWeb.Run.Costs.a_run(%{"runs" => 2, "spent" => "0.30", "unpriced" => 0})
      "$0.15"
  """
  @spec a_run(map() | nil) :: String.t()
  def a_run(%{"runs" => runs} = costs) when runs > 0, do: costs |> average() |> text()
  def a_run(_none), do: gettext("n/a")

  @doc "Whether `a_run/1` of `costs` is an amount: false when none of its calls has a known price."
  @spec a_run_known?(map()) :: boolean()
  def a_run_known?(costs), do: costs |> average() |> unknown?() |> Kernel.not()

  @doc "What the cost of a workflow's run says on hover (`title/1`), nil when nothing is missing."
  @spec a_run_title(map() | nil) :: String.t() | nil
  def a_run_title(%{"runs" => runs} = costs) when runs > 0, do: costs |> average() |> title()
  def a_run_title(_none), do: nil

  defp average(%{"runs" => runs, "spent" => spent, "unpriced" => unpriced}),
    do: %{cost: spent |> Decimal.new() |> Decimal.div(runs), unpriced_calls: unpriced}

  @doc """
  What the tries of one step of a run's lane (`MishkaAutomationWeb.Run.Page.lane/1`) cost, added
  up; nil when the page holds none of them (not reached, or once for each item of a list).
  """
  @spec of_step(map()) :: spent() | nil
  def of_step(%{attempts: [_one | _more] = tries}) do
    %{
      cost: tries |> Enum.map(& &1.cost) |> Enum.reduce(Decimal.new(0), &Decimal.add/2),
      unpriced_calls: Enum.sum_by(tries, & &1.unpriced_calls)
    }
  end

  def of_step(_step), do: nil

  @doc """
  The cost chip of the record's head: "no cost yet" before the step spent anything, else what it
  cost so far; nil when the page holds none of its tries.
  """
  @spec chip(map()) :: String.t() | nil
  def chip(%{state: :todo}), do: gettext("no cost yet")
  def chip(%{state: :skipped}), do: SpendPage.money(Decimal.new(0), 3)

  def chip(step) do
    case of_step(step) do
      nil -> nil
      spent -> so_far(step, spent, 3)
    end
  end

  @doc """
  Whether a call of the step's model (a step of the lane) was ended before it answered, by a stop or
  the step's time limit: its usage row says what is known of it (`MishkaAutomation.Spend.Cut`).
  """
  @spec cut_call?(map()) :: boolean()
  def cut_call?(%{attempts: [_one | _more] = tries}),
    do: Enum.any?(tries, &(Map.get(&1, :cut_calls, 0) > 0))

  def cut_call?(_step), do: false

  @doc """
  Whether a coding agent worked for the step (a step of the lane) and none of its calls says what it cost:
  that is not known, so it is never shown as nothing.
  """
  @spec told_none?(map()) :: boolean()
  def told_none?(%{attempts: tries}) do
    Enum.any?(tries, &Map.get(&1, :agent_told_no_cost?, false)) and
      Enum.all?(tries, &(Decimal.eq?(&1.cost, 0) and &1.unpriced_calls == 0 and &1.tokens == 0))
  end

  @doc "What a try of a step cost, once it ended, in the table of the run's steps."
  @spec row_text(spent(), map()) :: String.t()
  def row_text(row, step), do: if(told_none?(step), do: gettext("not told"), else: text(row))

  @doc "What `row_text/2` says on hover, or nil."
  @spec row_title(spent(), map()) :: String.t() | nil
  def row_title(row, step),
    do: if(told_none?(step), do: gettext("Its agent told no cost."), else: title(row))

  # A step that has not ended and spent nothing yet may still call its model: nothing is said of it.
  defp so_far(step, spent, places) do
    case cut_call?(step) and unknown?(spent) do
      true -> gettext("cost not known")
      false -> counted(step, spent, places)
    end
  end

  defp counted(%{state: state} = step, %{cost: cost, unpriced_calls: unpriced} = spent, places) do
    nothing? = unpriced == 0 and Decimal.eq?(cost, 0)

    cond do
      nothing? and state in [:todo, :run, :wait] -> gettext("no cost yet")
      told_none?(step) -> gettext("cost not told")
      true -> text(spent, places)
    end
  end

  # What the step's cost is of the run's, or why there is none to say: it called no model, or a
  # model with no known price, its own or another step's.
  defp cost_note(step, sums, run) do
    case cut_call?(step) do
      true -> gettext("a call was cut, what it cost is not all known")
      false -> counted_note(step, sums, run)
    end
  end

  defp counted_note(step, %{model_calls: 0, unpriced_calls: 0} = sums, run) do
    cond do
      Decimal.gt?(sums.cost, 0) -> of_run(sums, run)
      step.state in [:todo, :run, :wait] -> gettext("no model was called yet")
      told_none?(step) -> gettext("its agent told no cost")
      true -> gettext("no model was called")
    end
  end

  defp counted_note(_step, sums, run), do: of_run(sums, run)

  defp of_run(sums, run) do
    case {unknown?(sums), unknown?(run)} do
      {true, _run} -> gettext("its model has no known price")
      {false, true} -> gettext("another step's model has no known price")
      {false, false} -> gettext("of {$cost} for the run", cost: text(run, 3))
    end
  end

  @doc """
  The tool calls of a step that is itself a tool call ("Use a CMS tool"): its tries that called
  the tool, not those only written down in the sandbox.
  """
  @spec tool_tries(map()) :: non_neg_integer()
  def tool_tries(%{attempts: tries}) do
    Enum.count(
      tries,
      &(is_binary(&1.tool) and not &1.recorded and &1.state in [:succeeded, :failed])
    )
  end

  @doc """
  The four tiles of a step's Cost tab, `%{key:, label:, value:, note:, title:}`: its model calls
  with their tokens, its tool calls, its tries and what it cost, of what `run` cost
  (`MishkaAutomation.Spend.Page.step/5`'s sums, and the step of the lane).
  """
  @spec tiles(map(), map(), map()) :: [map()]
  def tiles(sums, step, run) do
    tries = tries(step)

    [
      %{
        key: "model",
        label: gettext("Model calls"),
        value: Localized.number(sums.model_calls),
        note: call_tokens(step, sums),
        title: nil
      },
      %{
        key: "tools",
        label: gettext("Tool calls"),
        value: Localized.number(sums.tool_calls + tool_tries(step)),
        note: gettext("through the hub"),
        title: nil
      },
      %{
        key: "tries",
        label: gettext("Attempts"),
        value: Localized.number(length(tries)),
        note: retries(tries),
        title: nil
      },
      %{
        key: "cost",
        label: gettext("Cost"),
        value: so_far(step, sums, 3),
        note: cost_note(step, sums, run),
        title: title(sums)
      }
    ]
  end

  defp call_tokens(step, sums) do
    case cut_call?(step) do
      true -> gettext("a call was cut, its tokens are not all known")
      false -> called_tokens(sums)
    end
  end

  # A coding agent tells its tokens and how often it called, but only the site's own calls are counted.
  defp called_tokens(%{model_calls: 0, tokens_in: read, tokens_out: written} = sums)
       when read + written > 0,
       do: gettext("by its agent: {$tokens}", tokens: tokens(%{sums | model_calls: 1}))

  defp called_tokens(sums), do: tokens(sums)

  # A step that waited and went on (a person's answer, a pause of its provider) has a row for each
  # part of the same try; only a retry is another one.
  defp tries(%{attempts: rows}), do: Enum.uniq_by(rows, &{&1.key, &1.attempt})

  @doc """
  The tokens of some calls: "21,300 in · 3,480 out · cache 71%", without the cache when nothing
  was read from one, "no model" with no call. `tokens_in` is every token in, the cached ones too
  (`all_in/1`).
  """
  @spec tokens(map()) :: String.t()
  def tokens(%{model_calls: 0}), do: gettext("no model")

  def tokens(%{cache_read: 0} = sums),
    do:
      gettext("{$in} in · {$out} out",
        in: Localized.number(sums.tokens_in),
        out: Localized.number(sums.tokens_out)
      )

  def tokens(sums),
    do:
      gettext("{$in} in · {$out} out · cache {$share}%",
        in: Localized.number(sums.tokens_in),
        out: Localized.number(sums.tokens_out),
        share: round(sums.cache_read / max(sums.tokens_in, 1) * 100)
      )

  @doc "Every token in of one call or turn: those charged in full, read from the cache and written to it."
  @spec all_in(map()) :: non_neg_integer()
  def all_in(%{tokens_in: tokens_in, cache_read: read, cache_write: write}),
    do: tokens_in + read + write

  defp retries(tries) do
    case Enum.count(tries, &(&1.attempt > 1)) do
      0 ->
        gettext("no retry")

      count ->
        gettext(
          ".input {$count :number}\n.match $count\none {{{$count} retry}}\n* {{{$count} retries}}",
          count: count
        )
    end
  end

  @doc """
  The bar of "Budget for this run": what `run` cost, how far that is on the way to where its
  tightest budget stops it (`MishkaAutomation.Spend.Page.run_budget/2`), and the words on its
  right: "stops at $0.50" (with the budget's own words as `named`), "no room left" once it is
  there, "no limit set" with no budget.
  """
  @spec bar(map(), map() | nil) :: %{
          spent: String.t(),
          title: String.t() | nil,
          pct: float(),
          limit: String.t(),
          named: String.t() | nil
        }
  def bar(run, budget),
    do: %{
      spent: spent_words(run),
      title: title(run),
      pct: pct(run, budget),
      limit: limit(run, budget),
      named: budget && Gate.named(budget)
    }

  defp spent_words(run) do
    case unknown?(run) do
      true -> Words.none()
      false -> gettext("{$spent} spent", spent: text(run, 3))
    end
  end

  defp pct(_run, nil), do: 0.0
  defp pct(run, %{stops_at: stops_at}), do: SpendPage.pct(run.cost, stops_at)

  defp limit(_run, nil), do: gettext("no limit set")

  defp limit(run, %{stops_at: stops_at}) do
    case Decimal.gt?(stops_at, run.cost) do
      true -> gettext("stops at {$cap}", cap: SpendPage.money(stops_at, places(stops_at)))
      false -> gettext("no room left")
    end
  end

  # Below a cent two decimals would say "$0.00".
  defp places(sum), do: if(Decimal.lt?(sum, @cent), do: 3, else: 2)
end
