# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Stats do
  @moduledoc """
  What this node keeps of its memory runs (#142, ADR 0017), all in public ETS tables
  `MishkaAutomation.Memory.Keeper` owns, written by the runs and their watchers with no process
  in between:

    * **counts**, a row a workflow: runs started, ended `:ok`, `:failed`, `:timeout`,
      `:over_budget`, `:crashed`, `:cancelled`, refused, run durable when full (`spilled`), and
      their milliseconds in all, and how many ended in each run time bucket (`bounds/0`), all in
      one `:ets.update_counter/4` a run (`count/3`, `refused/2`, `spilled/2`). Every minute
      `flush/0` writes them as one `MishkaAutomation.MemoryStat` row a workflow and starts again
      from zero; the minute before is kept, so what a page reads slides over the last 60
      seconds (`counts/1`), and p50 and p99 come from the buckets (`percentile/2`);
    * **the last failures** of each workflow, a ring of its `keep_failures` (50 by default, at
      most 200): when, the step, how it ended and the sentence, and the input only when the
      workflow keeps it (`keep_failure_input`), since that is personal data held in memory
      (`failures/1`);
    * **samples**: one run in `sample_every` (1,000 by default) and the first
      20 failures of a workflow each minute, kept as a real `MishkaAutomation.Run` with
      `mode: :memory` (`sample/4`). They wait in a buffer the owner process writes every second
      (`flush_samples/0`), never inside a run.

  A node that stops writes its counts and samples first (`MishkaAutomation.LastWrites`); its ring is lost.
  A node that crashes loses all of it: the counts of up to a minute, the ring and the samples not
  yet written.
  """

  require Ash.Query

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
    total_ms: 8,
    crashed: 9,
    cancelled: 10,
    spilled: 11
  }
  @bounds [5, 10, 25, 50, 100, 250, 500, 1_000, 2_500, 5_000, 10_000]
  @first_bucket 12
  @buckets for i <- 0..length(@bounds), do: {{:ms, i}, @first_bucket + i}
  @empty List.to_tuple([nil | List.duplicate(0, 10 + length(@bounds) + 1)])
  @window_ms 60_000

  @doc false
  @spec tables() :: :ok
  def tables do
    :ets.new(@counts, [:named_table, :public, :set, write_concurrency: true])
    :ets.new(@failures, [:named_table, :public, :set, write_concurrency: true])
    :ets.new(@samples, [:named_table, :public, :set, write_concurrency: true])
    :ets.insert(@counts, {:window, System.monotonic_time(:millisecond)})
    :ok
  end

  @doc "The upper bounds of the run time buckets, in milliseconds; a last bucket holds the longer."
  @spec bounds() :: [pos_integer()]
  def bounds, do: @bounds

  @doc """
  Counts a run of `plan` (or of any map with its `:workflow_id` and `:site_id`) that ended
  `outcome` after `ms` milliseconds: one the walk answered (`:ok`, `:failed`, `:timeout`,
  `:over_budget`), or one its watcher saw end otherwise (`:crashed`, `:timeout`, `:cancelled`).
  """
  @spec count(map(), atom(), integer()) :: :ok
  def count(%{workflow_id: workflow_id, site_id: site_id}, outcome, ms) do
    ms = max(ms, 0)
    bump(workflow_id, site_id, [{2, 1}, {@positions[outcome], 1}, {8, ms}, {bucket(ms), 1}])
  end

  defp bucket(ms), do: @first_bucket + Enum.count(@bounds, &(ms > &1))

  @doc "Counts a start of `workflow_id` of `site_id` that ran durable, as its workflow said when full."
  @spec spilled(String.t(), String.t()) :: :ok
  def spilled(workflow_id, site_id), do: bump(workflow_id, site_id, [{11, 1}])

  @doc "Counts a run of the workflow `workflow_id` of `site_id` that was refused."
  @spec refused(String.t(), String.t()) :: :ok
  def refused(workflow_id, site_id), do: bump(workflow_id, site_id, [{7, 1}])

  defp bump(workflow_id, site_id, ops) do
    :ets.update_counter(
      @counts,
      {workflow_id, site_id},
      ops,
      put_elem(@empty, 0, {workflow_id, site_id})
    )

    :ok
  end

  @doc """
  This node's counts of `workflow_id` in the last minute, by name, with its run time buckets
  (`{:ms, i}`, see `percentile/2`). The minute slides: the counts since the last flush, and the
  minute before weighed by how much of it is still in the last 60 seconds.
  """
  @spec counts(String.t()) :: %{(atom() | {:ms, non_neg_integer()}) => non_neg_integer()}
  def counts(workflow_id) do
    current =
      case :ets.match_object(@counts, row_of(workflow_id)) do
        [row] -> row
        [] -> @empty
      end

    before =
      case :ets.match(@counts, {{:prev, workflow_id, :_}, :_, :"$1"}) do
        [[row]] -> row
        [] -> nil
      end

    slid(named(current), before && named(before), weight())
  end

  @doc """
  When `workflow` last ran in memory, to the minute, as `actor` may read its counts: now when this node
  ran it in the last minute, else the newest minute written of any node; nil when it never did.
  """
  @spec last_at(map(), map() | nil) :: DateTime.t() | nil
  def last_at(%{id: id, site_id: site_id}, actor) do
    case counts(id) do
      %{started: started} when started > 0 -> DateTime.utc_now()
      _quiet -> written_at(id, tenant: site_id, actor: actor)
    end
  end

  defp written_at(workflow_id, opts) do
    MishkaAutomation.MemoryStat
    |> Ash.Query.filter(workflow_id == ^workflow_id and started > 0)
    |> Ash.Query.sort(minute: :desc)
    |> Ash.Query.select([:minute])
    |> Ash.Query.limit(1)
    |> Ash.read_one(opts)
    |> case do
      {:ok, %{minute: minute}} -> minute
      _none -> nil
    end
  end

  defp named(row),
    do:
      Map.new(Map.to_list(@positions) ++ @buckets, fn {name, at} -> {name, elem(row, at - 1)} end)

  defp weight do
    started =
      case :ets.lookup(@counts, :window) do
        [{:window, at}] -> at
        [] -> System.monotonic_time(:millisecond)
      end

    max(@window_ms - (System.monotonic_time(:millisecond) - started), 0) / @window_ms
  end

  defp slid(current, nil, _weight), do: current

  defp slid(current, before, weight),
    do: Map.merge(current, before, fn _name, now, was -> now + round(was * weight) end)

  @doc """
  The run time under which `share` (0.5 for p50, 0.99 for p99) of the runs in `counts` ended:
  the upper bound of their bucket in milliseconds, `:over` past the last bound, nil with no run.
  """
  @spec percentile(map(), float()) :: pos_integer() | :over | nil
  def percentile(counts, share) do
    sizes = for {name, _at} <- @buckets, do: Map.get(counts, name, 0)

    case Enum.sum(sizes) do
      0 -> nil
      total -> reached(sizes, @bounds, share * total, 0)
    end
  end

  defp reached([size | _rest], [bound | _bounds], wanted, seen) when seen + size >= wanted,
    do: bound

  defp reached([size | rest], [_bound | bounds], wanted, seen),
    do: reached(rest, bounds, wanted, seen + size)

  defp reached(_sizes, [], _wanted, _seen), do: :over

  @doc """
  This node's counts in the last minute of every workflow that has any, by site:
  `%{site_id => %{workflow_id => counts}}`, each `counts` as `counts/1` answers it (sliding).
  """
  @spec by_site() :: %{String.t() => %{String.t() => %{atom() => non_neg_integer()}}}
  def by_site do
    current =
      @counts
      |> :ets.select([{current_row(), [{:is_binary, :"$1"}], [:"$_"]}])
      |> Map.new(fn row -> {elem(row, 0), named(row)} end)

    before =
      @counts
      |> :ets.select([{{{:prev, :"$1", :"$2"}, :_, :"$3"}, [], [{{{{:"$1", :"$2"}}, :"$3"}}]}])
      |> Map.new(fn {key, row} -> {key, named(row)} end)

    weight = weight()
    empty = named(@empty)

    current
    |> Map.keys()
    |> Enum.concat(Map.keys(before))
    |> Enum.uniq()
    |> Enum.reduce(%{}, fn {workflow_id, site_id} = key, acc ->
      counts = slid(Map.get(current, key, empty), Map.get(before, key), weight)
      Map.update(acc, site_id, %{workflow_id => counts}, &Map.put(&1, workflow_id, counts))
    end)
  end

  defp current_row do
    [{:"$1", :"$2"} | List.duplicate(:_, tuple_size(@empty) - 1)] |> List.to_tuple()
  end

  @doc """
  Keeps a failure of a run of `plan` in its workflow's ring: `answer` is `MishkaAutomation.Memory.Run`'s
  (`:error` and `:step`), `meta` holds `:key` (the run's key) and `:input`.
  """
  @spec failed(map(), atom(), map(), map()) :: :ok
  def failed(%{memory: memory} = plan, outcome, answer, meta) do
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

  @doc """
  How many failures of `workflow_id` this node kept since it started, kept ones and ones its ring
  let go: one ETS lookup. A page that shows "Last failures" reads them again when it moves.
  """
  @spec failure_count(String.t()) :: non_neg_integer()
  def failure_count(workflow_id) do
    case :ets.lookup(@failures, {workflow_id, :n}) do
      [{_key, n}] -> n
      [] -> 0
    end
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

  @doc """
  Keeps a start of `workflow` (the trigger cache's, `MishkaAutomation.Memory.Triggers`) skipped
  while a connection is refused (ADR 0020), or because its own person may not start it, as a `skipped` run whose error is `note`, when it is
  one of the first #{@failed_samples} failures of its minute: buffered, written by
  `flush_samples/0`. `meta` holds `:input`, `:start_key` and `:started_by_kind`.
  """
  @spec skipped(map(), String.t(), map()) :: :ok
  def skipped(workflow, note, meta) do
    if failed_sample?(%{workflow_id: workflow.id}) do
      row = %{
        workflow_id: workflow.id,
        version_id: workflow.live_version_id,
        input: meta[:input] || %{},
        data: %{},
        state: :skipped,
        start_key: meta[:start_key] || "trigger",
        started_by_kind: meta[:started_by_kind] || :webhook,
        error: note,
        steps_done: 0,
        finished_at: DateTime.utc_now(),
        level_at_start: workflow.level || 1
      }

      :ets.insert(@samples, {make_ref(), workflow.site_id, row})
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

  @doc """
  Writes the buffered samples, each as its own run (a run takes the next number of its site,
  `MishkaAutomation.Resources.Changes.PutNumber`, so they are not written in bulk). The owner
  process calls it every second.
  """
  @spec flush_samples() :: :ok
  def flush_samples do
    for {ref, _site_id, _row} <- :ets.tab2list(@samples),
        {_ref, site_id, row} <- :ets.take(@samples, ref) do
      MishkaAutomation.Run
      |> Ash.Changeset.for_create(:keep_memory, row, tenant: site_id, context: @engine)
      |> Ash.create()
    end

    :ok
  end

  @doc "Whether samples wait to be written."
  @spec samples?() :: boolean()
  def samples?, do: :ets.info(@samples, :size) > 0

  @doc """
  Writes each workflow's counts since the last flush as one `MishkaAutomation.MemoryStat` row of
  this node and the minute, and starts them again from zero, keeping them as the minute before,
  which `counts/1` and `by_site/0` weigh in so the numbers slide; a minute before that is
  dropped. The owner process calls it every minute, in a task.
  """
  @spec flush() :: :ok
  def flush do
    minute = DateTime.utc_now() |> DateTime.truncate(:second) |> Map.put(:second, 0)
    node = Atom.to_string(node())
    minute_now = div(System.system_time(:second), 60)
    flush = :erlang.unique_integer([:monotonic])

    @counts
    |> :ets.tab2list()
    |> Enum.each(&flushed(&1, minute, node, minute_now, flush))

    :ets.select_delete(@counts, [{{{:prev, :_, :_}, :"$1", :_}, [{:<, :"$1", flush}], [true]}])
    :ets.insert(@counts, {:window, System.monotonic_time(:millisecond)})
    :ok
  end

  defp flushed(row, minute, node, _now, flush)
       when tuple_size(row) == tuple_size(@empty) and is_binary(elem(elem(row, 0), 1)) do
    for row <- :ets.take(@counts, elem(row, 0)), do: counted(row, minute, node, flush)
    :ok
  end

  defp flushed({{:failed_sample, _workflow, at} = key, _count}, _minute, _node, now, _started)
       when at < now do
    :ets.delete(@counts, key)
  end

  defp flushed(_row, _minute, _node, _now, _started), do: :ok

  defp counted(row, minute, node, flush) do
    {workflow_id, site_id} = elem(row, 0)
    :ets.insert(@counts, {{:prev, workflow_id, site_id}, flush, row})

    attrs =
      Map.new(@positions, fn {name, at} -> {name, elem(row, at - 1)} end)
      |> Map.merge(%{workflow_id: workflow_id, node: node, minute: minute})

    MishkaAutomation.MemoryStat
    |> Ash.Changeset.for_create(:write, attrs, tenant: site_id, context: @engine)
    |> Ash.create()
  end

  defp row_of(workflow_id),
    do:
      @empty
      |> Tuple.to_list()
      |> Enum.map(fn _any -> :_ end)
      |> List.to_tuple()
      |> put_elem(0, {workflow_id, :_})

  @doc "Forgets everything this node kept of `workflow_id`: its counts, ring and sample count."
  @spec forget(String.t()) :: :ok
  def forget(workflow_id) do
    :ets.match_delete(@counts, row_of(workflow_id))
    :ets.match_delete(@counts, {{:prev, workflow_id, :_}, :_, :_})
    :ets.match_delete(@failures, {{workflow_id, :_}, :_, :_})
    :ets.delete(@failures, {workflow_id, :n})
    :ets.delete(@counts, {:sample, workflow_id})
    :ok
  end
end
