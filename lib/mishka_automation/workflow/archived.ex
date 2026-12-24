# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Archived do
  @moduledoc """
  An archived workflow runs nothing: the runs it still has end, and their cards with them (ADR 0058).

    * At once: no card of its runs can be answered
      (`MishkaAutomation.Resources.Validations.MayAnswer`), and nothing starts.
    * A minute later (`grace/0`): each run that still waits, works or waits for its turn is stopped
      with the archive's reason, as if the person who archived it had pressed Stop. Until then an Undo
      brings the workflow back with every run it had.

  One job a workflow (`:end_archived`) does it, a batch at a time, and queues itself again while more
  are left. The same trigger looks every five minutes for archived workflows that still have runs, so a
  lost job ends nothing later than that.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import Ash.Expr, only: [expr: 1]
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.{Run, Workflow}
  alias MishkaCmsCore.Accounts.User

  @grace 60
  @batch 200
  @going [:held, :queued, :running, :waiting]

  @doc "How long the runs of a workflow just archived are left, in seconds."
  @spec grace() :: pos_integer()
  def grace, do: @grace

  @doc "The uniqueness of a workflow's `:end_archived` job: one that has not begun."
  @spec one_job() :: keyword()
  def one_job,
    do: [
      period: :infinity,
      states: [:available, :scheduled, :retryable],
      keys: [:primary_key]
    ]

  @doc "Queues the job that ends the runs of `workflow`, in `seconds`."
  @spec queue(Workflow.t(), non_neg_integer()) :: :ok
  def queue(workflow, seconds) do
    at = DateTime.add(DateTime.utc_now(), seconds, :second)
    AshOban.run_trigger(workflow, :end_archived, tenant: workflow.site_id, scheduled_at: at)
    :ok
  end

  @doc "Stops the oldest runs of the archived `workflow` that have not ended, and queues the rest."
  @spec end_runs(Workflow.t()) :: :ok
  def end_runs(workflow) do
    person = archived_by(workflow)
    runs = going(workflow)
    Enum.each(runs, &stop(&1, reason(workflow), person))

    case length(runs) do
      @batch -> queue(workflow, 0)
      _fewer -> :ok
    end
  end

  # Read of no site: a master who archived it has none.
  defp archived_by(%{archived_by_id: nil}), do: nil

  defp archived_by(%{archived_by_id: id}),
    do: Ash.get!(User, id, tenant: nil, authorize?: false, error?: false)

  defp going(workflow) do
    Run
    |> Ash.Query.filter(workflow_id == ^workflow.id and state in ^@going)
    |> Ash.Query.sort(id: :asc)
    |> Ash.Query.limit(@batch)
    |> Ash.read!(tenant: workflow.site_id, authorize?: false)
  end

  # A run that ended by itself in between refuses the stop, and there is nothing left to stop.
  defp stop(run, reason, person) do
    run
    |> Ash.Changeset.for_update(:cancel, %{reason: reason},
      tenant: run.site_id,
      actor: person,
      authorize?: false
    )
    |> Ash.update()
    |> case do
      {:ok, _stopped} -> :ok
      {:error, %{errors: [%InvalidAttribute{field: :state}]}} -> :ok
      {:error, error} -> raise error
    end
  end

  defp reason(%{archived_reason: why}) when is_binary(why) and why != "",
    do: plain("default", gettext_noop("Its workflow was archived: {$why}"), why: why)

  defp reason(_workflow), do: plain("default", gettext_noop("Its workflow was archived."), [])

  @doc """
  What an archive ends, for the question before it: how many runs of `workflows` have not ended
  (`runs`), and how many of those wait for a person (`cards`). Two reads for any number of them.
  """
  @spec ends([Workflow.t()]) :: %{runs: non_neg_integer(), cards: non_neg_integer()}
  def ends(workflows) do
    workflows
    |> Enum.group_by(& &1.site_id, & &1.id)
    |> Enum.map(fn {site_id, ids} ->
      Run
      |> Ash.Query.filter(workflow_id in ^ids and state in ^@going)
      |> Ash.aggregate!(
        [
          {:runs, :count},
          {:cards, :count,
           query: [filter: expr(exists(waits, state == :open and kind == :decision))]}
        ],
        tenant: site_id,
        authorize?: false
      )
    end)
    |> Enum.reduce(
      %{runs: 0, cards: 0},
      &Map.merge(&1, &2, fn _key, one, other -> one + other end)
    )
  end

  @doc "What the question before an archive says of the runs it ends; empty when none is left."
  @spec said(%{runs: non_neg_integer(), cards: non_neg_integer()}) :: String.t()
  def said(%{runs: 0}), do: ""

  def said(%{runs: runs, cards: 0}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 run has not ended. It is stopped a minute after this, and does not go on when you restore the workflow.}}\n* {{{$count} runs have not ended. They are stopped a minute after this, and do not go on when you restore the workflow.}}",
        count: runs
      )

  def said(%{runs: runs, cards: cards}),
    do:
      said(%{runs: runs, cards: 0}) <>
        " " <>
        gettext(
          ".input {$count :number}\n.match $count\none {{1 of them waits for a person: its card can't be answered any more.}}\n* {{{$count} of them wait for a person: their cards can't be answered any more.}}",
          count: cards
        )

  @doc "Why a card of an archived workflow can't be answered, in the minute before it is closed."
  @spec lock_sentence() :: String.t()
  def lock_sentence,
    do:
      gettext(
        "Its workflow was archived, so its run ends within a minute and nobody has to answer this. To answer it, press Undo or restore the workflow first."
      )
end
