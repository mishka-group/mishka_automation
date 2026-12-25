# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.Log do
  @moduledoc """
  The saved receipts (`MishkaAutomation.Receipt`) as lines of the Control room's log (#82), beside
  the runs' lines (`MishkaAutomation.Run.Log`): source `:receipt`, the time is `finished_at`, the
  trace id is the receipt id.

  A receipt's **level** comes from its status:

  | Status | Level |
  |---|---|
  | `:verified` | info |
  | `:partial`, `:unverified` | warn |
  | `:failed` | error |

  `filter/2` keeps the receipts the log's arguments name; each adds up: `since` and `until` (on
  `finished_at`), `level` (this level and up), `levels` (these levels alone), `source` (a receipt is kept when no source is
  picked or `receipt` is one of them), `q` (each word is found in the operation, the receipt id or
  the subject id), `site_id` (one site of a master's All sites), `receipt_id` (one receipt, "Only
  its events"), and the receipt's own filters, `op` (one operation), `rstatus` (one status),
  `rsource` (who: `agent`, `person`, `system`) and `rnode` (the node the operation ran on). `run_id`
  keeps the receipts the steps of that run name (`MishkaAutomation.StepRun`), its items' included. The
  other filters of runs (`workflow_id`, `project_id`, `started_by`) and "Done by" keep no receipt.
  """

  require Ash.Query

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Run.Log, as: RunLog

  @statuses [:verified, :partial, :unverified, :failed]
  @who [:agent, :person, :system]
  @person_sources [:admin, :api]
  @run_args [:workflow_id, :project_id, :started_by, :by]

  @doc "The statuses of a receipt, the order the Status filter lists them."
  @spec statuses() :: [atom()]
  def statuses, do: @statuses

  @doc "Who a receipt's Who filter (`rsource`) names."
  @spec who() :: [atom()]
  def who, do: @who

  @doc "The level of a receipt of `status`, see the moduledoc."
  @spec level_of(atom()) :: atom()
  def level_of(:verified), do: :info
  def level_of(:failed), do: :error
  def level_of(_partial_or_unverified), do: :warn

  @doc "The statuses whose level is `level` or above."
  @spec statuses_from(atom() | String.t() | nil) :: [atom()]
  def statuses_from(level) do
    levels = RunLog.from_level(level)
    Enum.filter(@statuses, &(level_of(&1) in levels))
  end

  @doc "Who a receipt of `source` (the core's `:agent`, `:admin`, `:api`, `:job`…) was made by."
  @spec who_of(atom()) :: atom()
  def who_of(:agent), do: :agent
  def who_of(source) when source in @person_sources, do: :person
  def who_of(_job_or_system), do: :system

  @doc """
  Whether the log's arguments keep receipts at all: no source is picked or `receipt` is one of
  them, and no filter only runs have is on.
  """
  @spec shown?(map()) :: boolean()
  def shown?(args) do
    sources = RunLog.source_list(args[:source])

    (sources == [] or :receipt in sources) and
      Enum.all?(@run_args, &(args[&1] in [nil, ""]))
  end

  @doc "Whether the log's arguments keep the runs' lines: a receipt's own filters keep none."
  @spec runs_shown?(map()) :: boolean()
  def runs_shown?(args) do
    RunLog.source_list(args[:source]) != [:receipt] and
      Enum.all?([:op, :rstatus, :rsource, :rnode, :receipt_id], &(args[&1] in [nil, ""]))
  end

  @doc "Keeps the receipts every argument in `args` names (see the moduledoc)."
  @spec filter(Ash.Query.t(), map()) :: Ash.Query.t()
  def filter(query, args) do
    case shown?(args) do
      true ->
        query
        |> Reads.within(:finished_at, args[:since], args[:until])
        |> level(args[:level])
        |> levels(args[:levels])
        |> Reads.words(args[:q], &word/2)
        |> keep(:site_id, args[:site_id])
        |> keep(:receipt_id, args[:receipt_id])
        |> keep(:run_id, args[:run_id])
        |> keep(:operation, args[:op])
        |> keep(:node, args[:rnode])
        |> keep(:status, status(args[:rstatus]))
        |> who(who_atom(args[:rsource]))

      false ->
        Ash.Query.filter(query, false)
    end
  end

  defp level(query, level) when level in [nil, "", :debug, "debug", :info, "info"], do: query
  defp level(query, level), do: Ash.Query.filter(query, status in ^statuses_from(level))

  defp levels(query, none) when none in [nil, []], do: query

  defp levels(query, levels) do
    statuses = Enum.filter(@statuses, &(level_of(&1) in levels))
    Ash.Query.filter(query, status in ^statuses)
  end

  defp word(word, query) do
    like = "%" <> Value.escape_like(word) <> "%"

    Ash.Query.filter(
      query,
      ilike(operation, ^like) or ilike(receipt_id, ^like) or ilike(subject_id, ^like)
    )
  end

  defp keep(query, _name, value) when value in [nil, ""], do: query
  defp keep(query, :site_id, id), do: Ash.Query.filter(query, site_id == ^id)
  defp keep(query, :receipt_id, id), do: Ash.Query.filter(query, receipt_id == ^id)

  defp keep(query, :run_id, id) do
    Ash.Query.filter(
      query,
      fragment(
        "? IN (SELECT s.receipt_id FROM mishka_automation_step_runs AS s WHERE s.run_id = ? AND s.receipt_id IS NOT NULL)",
        receipt_id,
        type(^id, :uuid)
      )
    )
  end

  defp keep(query, :operation, name), do: Ash.Query.filter(query, operation == ^name)
  defp keep(query, :node, name), do: Ash.Query.filter(query, node == ^name)
  defp keep(query, :status, status), do: Ash.Query.filter(query, status == ^status)

  defp who(query, nil), do: query
  defp who(query, :agent), do: Ash.Query.filter(query, source == :agent)
  defp who(query, :person), do: Ash.Query.filter(query, source in ^@person_sources)

  defp who(query, :system),
    do: Ash.Query.filter(query, source not in ^[:agent | @person_sources])

  @doc "The status a word names, nil for any other."
  @spec status(term()) :: atom() | nil
  def status(word), do: Enum.find(@statuses, &(to_string(&1) == to_string(word)))

  @doc "Who a word names, nil for any other."
  @spec who_atom(term()) :: atom() | nil
  def who_atom(word), do: Enum.find(@who, &(to_string(&1) == to_string(word)))
end
