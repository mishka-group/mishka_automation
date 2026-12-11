# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Stats do
  @moduledoc """
  What this node keeps of its memory runs (#142, ADR 0015), all in public ETS tables the
  `MishkaAutomation.Memory.Admission` process owns, written by the runs themselves with no
  process in between:

    * **counts**, a row a workflow: runs started, ended `:ok`, `:failed`, `:timeout`,
      `:over_budget`, refused, and their milliseconds in all (`count/4`, `refused/2`). Every
      minute `flush/0` writes them as one `MishkaAutomation.MemoryStat` row a workflow and
      starts again from zero;
    * **the last failures** of each workflow, a ring of its `keep_failures` (50 by default, at
      most 200): when, the step, how it ended and the sentence, and the input only when the
      workflow keeps it (`keep_failure_input`), since that is personal data held in memory
      (`failures/1`);
    * **samples**: one run in `sample_every` (1,000 by default) and the first
      20 failures of a workflow each minute, kept as a real `MishkaAutomation.Run` with
      `mode: :memory` (`sample/4`). They wait in a buffer the owner process writes every second
      in one bulk insert a site (`flush_samples/0`), never inside a run.

  All of it is lost when the node stops: the counts of up to a minute, the ring and the samples
  not yet written.
  """

  alias MishkaAutomation.Memory.Plan

  @counts MishkaAutomation.Memory.Stats.Counts
  @failures MishkaAutomation.Memory.Stats.Failures
  @samples MishkaAutomation.Memory.Stats.Samples
  @failed_samples 20
  @engine %{private: %{ash_oban?: true}}

  @positions %{
    started: 2,
    ok: 3,
    failed: 4,
    timeout: 5,
    over_budget: 6,
    refused: 7,
    total_ms: 8
  }

  @doc false
  @spec tables() :: :ok
  def tables do
    :ets.new(@counts, [:named_table, :public, :set, write_concurrency: true])
    :ets.new(@failures, [:named_table, :public, :set, write_concurrency: true])
    :ets.new(@samples, [:named_table, :public, :set, write_concurrency: true])
    :ok
  end

  @doc "Counts a run of `plan` that ended `outcome` after `ms` milliseconds."
  @spec count(Plan.t(), MishkaAutomation.Memory.Run.outcome(), non_neg_integer()) :: :ok
  def count(%Plan{} = plan, outcome, ms) do
    bump(plan.workflow_id, plan.site_id, [{2, 1}, {@positions[outcome], 1}, {8, ms}])
  end

  @doc "Counts a run of the workflow `workflow_id` of `site_id` that was refused."
  @spec refused(String.t(), String.t()) :: :ok
  def refused(workflow_id, site_id), do: bump(workflow_id, site_id, [{7, 1}])

  defp bump(workflow_id, site_id, ops) do
    :ets.update_counter(
      @counts,
      {workflow_id, site_id},
      ops,
      {{workflow_id, site_id}, 0, 0, 0, 0, 0, 0, 0}
    )

    :ok
  end

  @doc "This node's counts of `workflow_id` since the last flush, by name."
  @spec counts(String.t()) :: %{atom() => non_neg_integer()}
  def counts(workflow_id) do
    row =
      case :ets.match_object(@counts, {{workflow_id, :_}, :_, :_, :_, :_, :_, :_, :_}) do
        [row] -> row
        [] -> {nil, 0, 0, 0, 0, 0, 0, 0}
      end

    Map.new(@positions, fn {name, at} -> {name, elem(row, at - 1)} end)
  end

  @doc """
  Keeps a failure of a run of `plan` in its workflow's ring: `answer` is `MishkaAutomation.Memory.Run`'s
  (`:error` and `:step`), `meta` holds `:key` (the run's key) and `:input`.
  """
  @spec failed(Plan.t(), MishkaAutomation.Memory.Run.outcome(), map(), map()) :: :ok
  def failed(%Plan{memory: memory} = plan, outcome, answer, meta) do
    keep = memory.keep_failures |> max(1) |> min(200)

    n =
      :ets.update_counter(@failures, {plan.workflow_id, :n}, {2, 1}, {{plan.workflow_id, :n}, 0})

    failure = %{
      at: DateTime.utc_now(),
      outcome: outcome,
      step: answer[:step],
      error: answer[:error],
      key: meta[:key],
      input: if(memory.keep_failure_input, do: meta[:input])
    }

    :ets.insert(@failures, {{plan.workflow_id, rem(n, keep)}, n, failure})
    :ok
  end

  @doc "The last failures this node kept of `workflow_id`, the newest first."
  @spec failures(String.t()) :: [map()]
  def failures(workflow_id) do
    @failures
    |> :ets.match_object({{workflow_id, :_}, :_, :_})
    |> Enum.sort_by(&elem(&1, 1), :desc)
    |> Enum.map(&elem(&1, 2))
  end

  @doc """
  Keeps a run of `plan` as a `MishkaAutomation.Run` row when it is its workflow's
  `sample_every`-th, or one of the first #{@failed_samples} failures of the minute: buffered,
  written by `flush_samples/0`. `meta` holds `:input`, `:start_key`, `:started_by_kind`,
  `:level` and `:steps`.
  """
  @spec sample(Plan.t(), MishkaAutomation.Memory.Run.outcome(), map(), map()) :: :ok
  def sample(%Plan{} = plan, outcome, answer, meta) do
    case sampled?(plan, outcome) do
      true -> :ets.insert(@samples, {make_ref(), plan.site_id, row(plan, outcome, answer, meta)})
      false -> true
    end

    :ok
  end

  defp sampled?(plan, outcome) do
    every = max(plan.memory.sample_every, 1)

    n =
      :ets.update_counter(
        @counts,
        {:sample, plan.workflow_id},
        {2, 1},
        {{:sample, plan.workflow_id}, 0}
      )

    rem(n, every) == 0 or (outcome != :ok and failed_sample?(plan))
  end

  defp failed_sample?(plan) do
    key = {:failed_sample, plan.workflow_id, div(System.system_time(:second), 60)}
    :ets.update_counter(@counts, key, {2, 1}, {key, 0}) <= @failed_samples
  end

  defp row(plan, outcome, answer, meta) do
    %{
      workflow_id: plan.workflow_id,
      version_id: plan.version_id,
      input: meta[:input] || %{},
      data: %{"output" => answer[:output], "memory_key" => meta[:key]},
      state: if(outcome == :ok, do: :succeeded, else: :failed),
      start_key: meta[:start_key] || "trigger",
      started_by_kind: meta[:started_by_kind] || :webhook,
      error: answer[:error],
      steps_done: answer[:steps] || 0,
      finished_at: DateTime.utc_now(),
      level_at_start: meta[:level] || 1
    }
  end

  @doc "Writes the buffered samples, one bulk insert a site. The owner process calls it every second."
  @spec flush_samples() :: :ok
  def flush_samples do
    @samples
    |> :ets.tab2list()
    |> Enum.map(fn {ref, site_id, row} ->
      :ets.delete(@samples, ref)
      {site_id, row}
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.each(fn {site_id, rows} ->
      Ash.bulk_create(rows, MishkaAutomation.Run, :keep_memory,
        tenant: site_id,
        context: @engine,
        return_errors?: true,
        stop_on_error?: false
      )
    end)
  end

  @doc "Whether samples wait to be written."
  @spec samples?() :: boolean()
  def samples?, do: :ets.info(@samples, :size) > 0

  @doc """
  Writes each workflow's counts since the last flush as one `MishkaAutomation.MemoryStat` row of
  this node and the minute, and starts them again from zero. The owner process calls it every
  minute, in a task.
  """
  @spec flush() :: :ok
  def flush do
    minute = DateTime.utc_now() |> DateTime.truncate(:second) |> Map.put(:second, 0)
    node = Atom.to_string(node())
    minute_now = div(System.system_time(:second), 60)

    @counts
    |> :ets.tab2list()
    |> Enum.each(&flushed(&1, minute, node, minute_now))
  end

  defp flushed({{workflow_id, site_id} = key, _, _, _, _, _, _, _}, minute, node, _now)
       when is_binary(site_id) do
    [row] = :ets.take(@counts, key)

    attrs =
      Map.new(@positions, fn {name, at} -> {name, elem(row, at - 1)} end)
      |> Map.merge(%{workflow_id: workflow_id, node: node, minute: minute})

    MishkaAutomation.MemoryStat
    |> Ash.Changeset.for_create(:write, attrs, tenant: site_id, context: @engine)
    |> Ash.create()

    :ok
  end

  defp flushed({{:failed_sample, _workflow, at} = key, _count}, _minute, _node, now)
       when at < now do
    :ets.delete(@counts, key)
  end

  defp flushed(_row, _minute, _node, _now), do: :ok

  @doc "Forgets everything this node kept of `workflow_id`: its counts, ring and sample count."
  @spec forget(String.t()) :: :ok
  def forget(workflow_id) do
    :ets.match_delete(@counts, {{workflow_id, :_}, :_, :_, :_, :_, :_, :_, :_})
    :ets.match_delete(@failures, {{workflow_id, :_}, :_, :_})
    :ets.delete(@failures, {workflow_id, :n})
    :ets.delete(@counts, {:sample, workflow_id})
    :ok
  end
end
