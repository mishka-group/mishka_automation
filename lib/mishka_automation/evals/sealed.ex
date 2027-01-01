# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Sealed do
  @moduledoc """
  The held-back examples of a suite, which decide about a draft and which nobody may tune it to (#339).

  In a run that tries something before it is used (`MishkaAutomation.Evals.Why.tried/0`) they count as every
  other example does, and are told as one count, never by name: whoever reads which of them failed writes the
  next prompt for them (`one/2`, `MishkaAutomation.Evals.Report.Publish`).

  They wear out all the same, since each decision tells a little of what they ask. Every such run counts on the
  held-back examples it asked (`decisions` of `MishkaAutomation.EvalCase`, `decided/1`), and from
  the tenth on the suite asks for new ones (`worn/1`, its `worn_count`). Using one for training and holding it
  back again does not start its count anew: what it asks was told already.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr, only: [expr: 1]
  import MishkaAutomation.Evals.Why, only: [is_tried: 1]
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.{EvalCase, EvalResult, EvalRun}
  alias MishkaAutomation.Evals.Clean

  @worn 10

  @doc "After how many decisions a held-back example has told too much."
  @spec most() :: pos_integer()
  def most, do: @worn

  @doc "Counts the ended `run` on each held-back example it asked, when it tried something. One update."
  @spec decided(EvalRun.t()) :: :ok
  def decided(%{why: why, id: run_id, site_id: site_id}) when is_tried(why) do
    %Ash.BulkResult{status: :success} =
      EvalCase
      |> Ash.Query.filter(
        held and
          exists(EvalResult, run_id == ^run_id and case_id == parent(id) and is_nil(reused_id))
      )
      |> Ash.bulk_update(:decided, %{},
        strategy: [:atomic],
        tenant: site_id,
        authorize?: false,
        notify?: false,
        return_errors?: true
      )

    :ok
  end

  def decided(_other_run), do: :ok

  @doc """
  Which of `runs` (`id`, `workflow_id`, `input`) are held-back examples, or start as one does: no lesson learns from
  what the suite is to be judged by. One read, none for no run.
  """
  @spec of_runs(
          [
            %{
              required(:id) => String.t(),
              required(:workflow_id) => String.t(),
              required(:input) => map(),
              optional(atom()) => term()
            }
          ],
          String.t()
        ) :: MapSet.t(String.t())
  def of_runs([], _site_id), do: MapSet.new()

  def of_runs(runs, site_id) do
    workflows = runs |> Enum.map(& &1.workflow_id) |> Enum.uniq()

    held =
      EvalCase
      |> Ash.Query.filter(
        held and (from_run_id in ^Enum.map(runs, & &1.id) or suite.workflow_id in ^workflows)
      )
      |> Ash.Query.select([:id, :from_run_id, :input])
      |> Ash.Query.calculate(:workflow_id, :uuid, expr(suite.workflow_id))
      |> Ash.read!(tenant: site_id, authorize?: false)

    ids = MapSet.new(held, & &1.from_run_id)
    starts = MapSet.new(held, &{&1.calculations.workflow_id, &1.input["start"]})

    for run <- runs,
        run.id in ids or Enum.any?(starts(run, site_id), &({run.workflow_id, &1} in starts)),
        into: MapSet.new(),
        do: run.id
  end

  # An example keeps its start without its private details, so a run is compared with both.
  defp starts(%{input: input}, site_id) do
    case Clean.value(input, %{site_id: site_id, people: []}) do
      {:ok, cleaned} -> [input, cleaned]
      {:error, _cleaner} -> [input]
    end
  end

  @doc "Splits `results`, read with their `held`, into those of open examples and those of held-back ones."
  @spec split([map()]) :: {[map()], [map()]}
  def split(results), do: Enum.split_with(results, &(Map.get(&1, :held) != true))

  @doc "The held-back examples of `results` told as one, `said` made of their count; none for none."
  @spec one([map()], (pos_integer() -> String.t())) :: [map()]
  def one([], _said), do: []

  def one(results, said),
    do: [
      %{
        case_id: nil,
        name: plain("default", gettext_noop("Held-back examples"), []),
        said: said.(length(results))
      }
    ]

  @doc "What a suite with `count` held-back examples that decided too often says; nil for none."
  @spec worn(non_neg_integer() | nil) :: String.t() | nil
  def worn(count) when count in [0, nil], do: nil

  def worn(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 held-back example has steered {$most} decisions. Use it for training and hold a new one back.}}\n* {{{$count} held-back examples have steered {$most} decisions. Use them for training and hold new ones back.}}",
        count: count,
        most: @worn
      )
end
