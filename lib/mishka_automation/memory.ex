# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory do
  @moduledoc """
  Memory runs (#142, ADR 0017): the second run mode. A workflow whose `limits.run_mode` is
  `"memory"` runs each start as one task that walks its published version's plan
  (`MishkaAutomation.Memory.Plan`, `MishkaAutomation.Memory.Run`) and ends. It writes no `Run`,
  `StepRun`, `Wait` or `Branch` row, queues no Oban job and starts no Durable execution, so a
  node runs thousands at once for workflows that are short, never wait for a person and need not
  outlive a restart.

  ## Starting one

  `start/3` runs in the caller's process (a webhook request, an event hook) and never waits for a
  process: it reads the site's gate row (`MishkaAutomation.Memory.Gate`: its switch, limits and
  blocklist, one ETS lookup), takes a place (`MishkaAutomation.Memory.Admission.enter/2`, atomic
  counters) and starts the run's task
  under `MishkaAutomation.Memory.Runs`, a `PartitionSupervisor` of `Task.Supervisor`s (one a
  scheduler, so no one supervisor's mailbox is the limit), in a partition picked by a number of
  its own, never by the caller's key. The processes are laid out in
  `MishkaAutomation.Memory.Supervisor`. `call/3` does the same and waits for
  the run's answer, for a caller that answers with it (a webhook's `respond: "output"`).

  A start is refused, and nothing runs, with:

    * `:off`: a master has not turned memory runs on for the site (`sites_key/0`, picked on
      Automation's Settings page, Memory runs, as a script language's sites are), or took it off:
      the trigger then starts the run durable, as with `:durable`;
    * `:not_memory_capable`: the version does not build a plan, or the workflow's level is below
      the lowest at which no step asks a person (`Plan.min_level`);
    * `:too_large`: the input is over `memory.max_input_kb`;
    * `:blocked`: the site turned off one of the plan's step types or its blocklist
      (`MishkaAutomation.BlockRule`) blocks one, or the plan runs a Lua script and the site turned
      Lua off;
    * `:rate_limit`, `:workflow_limit`, `:site_limit`, `:node_limit`: a limit was full: the
      workflow's own `memory_at_once` (`:at_once` here), or one of
      `MishkaAutomation.Settings.Defaults.memory/1`;
    * `:paused`: the site or the workflow paused its memory runs, and `:durable`: one of them
      moved them to durable runs, which the trigger then starts (`MishkaAutomation.Memory.Control`);
    * `:draining`: the node is stopping (`drain/1`).

  ## The run's task

  Its caller writes it down with its deadline and tells the watcher of its partition
  (`MishkaAutomation.Memory.Watcher`), which gives its place back when the task ends, however it
  ends, stops it at its deadline, and counts it when it did not end by itself (a step raised,
  it passed its memory, it was stopped). The task caps its own heap (the site's
  `scripts.max_mb`, killed past it), runs the plan within `memory.max_run_ms` (or the workflow's
  shorter `max_run_seconds`), counts its outcome, keeps a failure in the workflow's ring and, now
  and then, a sample row (`MishkaAutomation.Memory.Stats`), and answers a waiting caller, all
  before its `:stop` event. It never gives back its own place.

  ## Telemetry

    * `[:mishka_cms, :automation_memory, :run, :start | :stop | :exception]` (a
      `:telemetry.span/3`) with `:site_id`, `:workflow_id`, `:version_id`, `:run_key` and
      `:start_key`; `:stop` adds `:outcome` (`:ok`, `:failed`, `:timeout`, `:over_budget`) and
      `:steps`;
    * `[:mishka_cms, :automation_memory, :run, :released]`, from the run's watcher once its task
      ended, however it ended (a killed task sends no `:stop`), `%{in_flight: n}` with
      `:site_id`, `:workflow_id`, `:run_key`, `:pid` and `:reason` (`MishkaAutomation.Memory.Watcher`);
    * `[:mishka_cms, :automation_memory, :run, :rejected]`, `%{count: 1}`, with `:site_id`,
      `:workflow_id` and `:reason`;
    * `[:mishka_cms, :automation_memory, :step, :stop]` with `:site_id`, `:workflow_id`,
      `:step_id` and `:outcome`, only for a workflow that asks for step events
      (`limits.memory.step_events`);
    * `[:mishka_cms, :automation_memory, :admission, :level]`, each second, `%{in_flight: n}`
      with `:sites`, each site's in flight;
    * `[:mishka_cms, :automation_memory, :drain, :start]`, `%{count: n}` the runs in flight, and
      `[:mishka_cms, :automation_memory, :drain, :stop]`, `%{duration: native, left: n}` the runs
      still running when the drain stopped waiting (`drain/1`).

  Their metadata never holds an input, a setting or a secret.

  ## What a crash loses

  A memory run is at most once from our side. When the node crashes these are lost, with no retry
  and no resume, and when it stops as at a deploy only the ring is, and a run that outlasts the
  drain below:

    * the runs in flight; a caller waiting for an answer sees its connection drop and tries again
      with the same event id, which the run hands its steps in their keys;
    * the counts not yet written (up to a minute of `MishkaAutomation.MemoryStat`);
    * the ring of last failures, and the samples not yet written (up to a second).

  A run that was not sampled has no page.

  ## A deploy drains

  When the server stops, the CMS closes its endpoint first, which answers the callers it holds. As
  Oban then stops its queues (`MishkaAutomation.LastWrites`), with the repo still up, the node
  closes to new memory runs (`drain/1`): each start is refused with `:draining`, or spilled to a
  durable run when the workflow says `on_full: "spill"`, and the node waits for the runs in flight
  to end, at most the app's `:memory` `drain_ms` (10,000 by default, `memory.max_run_ms`) and never
  into the last two seconds of Oban's grace. The run that brings the node's count to zero tells the
  waiter: nothing polls. Then the samples and the counts are written. What still runs after the
  wait is ended with its supervisor, counted in `left`.

  A workflow's cap, a site's and its starts a second hold for the whole cluster
  (`MishkaAutomation.Memory.Cluster`, #159); the most one node holds is that node's.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Memory.{Admission, Control, Gate, Plan, Run, Stats, Triggers, Watcher}
  alias MishkaCmsCore.Settings

  @runs MishkaAutomation.Memory.Runs
  @span [:mishka_cms, :automation_memory, :run]
  @drain [:mishka_cms, :automation_memory, :drain]
  @rejected [:mishka_cms, :automation_memory, :run, :rejected]
  @sites "automation.memory.sites"

  @typedoc "Why a start was refused."
  @type refusal ::
          :off
          | :not_memory_capable
          | :too_large
          | :blocked
          | :rate_limit
          | :workflow_limit
          | :site_limit
          | :node_limit
          | :paused
          | :durable
          | :draining

  @doc "The master-only setting that lists the sites memory runs are on for."
  @spec sites_key() :: String.t()
  def sites_key, do: @sites

  @doc "Whether memory runs are on for `site_id`: a master named it in `sites_key/0`. Read from the settings cache."
  @spec on?(String.t() | nil) :: boolean()
  def on?(site_id),
    do: is_binary(site_id) and site_id in List.wrap(Settings.get(@sites, []))

  @doc """
  Starts a memory run of `plan` with `input`, and answers at once: `{:ok, %{key:, pid:}}` or
  `{:error, refusal}`. `opts`:

    * `:start_key`, the start it begins at (the main one when not given), `:start_type` its
      trigger's type and `:started_by_kind` what started it (`:webhook`, `:event`, `:person`);
    * `:trigger_id`, the trigger whose money for the day its model calls count in
      (`MishkaAutomation.Guard.Limits`);
    * `:key`, the run's key, its steps' keys begin with (an event id, so a caller that tries again
      sends the same one); a new one when not given;
    * `:level`, the workflow's level now; `:actor`, the person it acts as (nil for a trigger);
    * `:at_once`, the workflow's own cap of runs in flight (`memory_at_once`), nil for none, and
      `:memory_state`, its own memory state (`MishkaAutomation.Memory.Control`), nil for `:on`;
    * `:depth`, the depth of the event that started it in a chain of workflows
      (`MishkaAutomation.Engine.Origin`), 0 when not given;
    * `:seen`, `{trigger_id, event_id}` a trigger's dedupe kept for this start, forgotten when the
      run does not end `:ok` (`MishkaAutomation.Memory.Triggers.unsee/1`);
    * `:within`, how many milliseconds it has at most, when that is less than its own time
      (`MishkaAutomation.Triggers.Answer`);
    * `:reply_to`, `{pid, ref}` sent `{ref, outcome, answer}` when the run ends (`call/3`), and
      `{ref, :answered, %{answer: map}}` as soon as an "Answer the caller" step is done.
  """
  @spec start(Plan.t(), map(), keyword()) :: {:ok, map()} | {:error, refusal()}
  def start(%Plan{site_id: site_id} = plan, input, opts \\ []) do
    gate = Gate.row(site_id)

    with :ok <- open(gate.state, opts[:memory_state]),
         :ok <- level(plan, opts[:level]),
         :ok <- fits(input, gate),
         :ok <- usable(plan, gate),
         {:ok, note, borrowed} <-
           Admission.enter(site_id, {plan.workflow_id, opts[:at_once]}, gate) do
      begin(plan, input, Keyword.put(opts, :borrowed, borrowed), gate, note)
    else
      {:error, reason} -> rejected(plan, reason)
    end
  end

  defp open(:off, _workflow), do: {:error, :off}

  defp open(site, workflow) do
    case Control.state(site, workflow) do
      :on -> :ok
      held -> {:error, held}
    end
  end

  defp usable(%Plan{lua?: true}, %{lua?: false}), do: {:error, :blocked}

  defp usable(plan, gate) do
    case Gate.blocked?(gate, plan.types) do
      true -> {:error, :blocked}
      false -> :ok
    end
  end

  defp level(%Plan{min_level: min}, level) when is_integer(level) and level < min,
    do: {:error, :not_memory_capable}

  defp level(_plan, _level), do: :ok

  defp fits(input, gate) do
    case :erlang.external_size(input) > gate.max_input_bytes do
      true -> {:error, :too_large}
      false -> :ok
    end
  end

  @limits [:rate_limit, :workflow_limit, :site_limit, :node_limit, :draining]

  @doc """
  Whether a start of `plan` refused with `reason` runs as a durable run instead: always when the
  site or the workflow moved its memory runs to durable (`:durable`) or a master took the site
  off the memory sites (`:off`), and when a limit was full or the node drains while the workflow
  says `on_full: "spill"`. Its caller (`MishkaAutomation.Memory.Fire`) then fires the trigger as a
  durable one.
  """
  @spec spills?(Plan.t() | map(), refusal()) :: boolean()
  def spills?(_plan, reason) when reason in [:durable, :off], do: true
  def spills?(%{memory: %{on_full: "spill"}}, reason) when reason in @limits, do: true
  def spills?(_plan, _reason), do: false

  @doc """
  Counts and tells a start of `plan`'s workflow that did not run in memory, and answers
  `{:error, reason}`: as spilled when it runs durable instead (`spills?/2`), else as refused.
  """
  @spec rejected(Plan.t() | map(), refusal()) :: {:error, refusal()}
  def rejected(plan, reason) do
    case spills?(plan, reason) do
      true -> Stats.spilled(plan.workflow_id, plan.site_id)
      false -> Stats.refused(plan.workflow_id, plan.site_id)
    end

    :telemetry.execute(@rejected, %{count: 1}, %{
      site_id: plan.site_id,
      workflow_id: plan.workflow_id,
      reason: reason
    })

    {:error, reason}
  end

  defp begin(plan, input, opts, gate, note) do
    key = opts[:key] || Ecto.UUID.generate()
    deadline = System.monotonic_time(:millisecond) + run_ms(plan, gate, opts[:within])

    ctx = %{
      key: key,
      site_id: plan.site_id,
      actor: opts[:actor],
      deadline: deadline,
      max_delay_ms: gate.max_delay_ms,
      script_ms: gate.script_ms,
      script_mb: gate.script_mb,
      depth: opts[:depth] || 0,
      touched: opts[:touched] || [],
      started_by_kind: opts[:started_by_kind],
      trigger_id: opts[:trigger_id],
      start_key: opts[:start_key] || "trigger",
      start_type: opts[:start_type],
      answer: teller(opts[:reply_to])
    }

    meta = %{
      key: key,
      input: input,
      start_key: ctx.start_key,
      started_by_kind: opts[:started_by_kind],
      level: opts[:level],
      reply_to: opts[:reply_to],
      seen: opts[:seen]
    }

    partition = rem(:erlang.unique_integer([:positive]), PartitionSupervisor.partitions(@runs))
    watcher = Watcher.of(partition)

    {:ok, pid} =
      Task.Supervisor.start_child(
        {:via, PartitionSupervisor, {@runs, partition}},
        fn -> run(held(plan), input, ctx, meta, gate.heap_words, watcher) end,
        restart: :temporary
      )

    :ok =
      Watcher.watch(watcher, %{
        pid: pid,
        partition: partition,
        site_id: plan.site_id,
        workflow_id: plan.workflow_id,
        version_id: plan.version_id,
        key: key,
        deadline: deadline,
        started: System.monotonic_time(:millisecond),
        memory: plan.memory,
        input: if(plan.memory.keep_failure_input, do: input),
        seen: opts[:seen],
        borrowed: opts[:borrowed]
      })

    Admission.entered(note)
    {:ok, %{key: key, pid: pid}}
  end

  defp run_ms(plan, gate, within) when is_integer(within), do: min(run_ms(plan, gate), within)
  defp run_ms(plan, gate, nil), do: run_ms(plan, gate)

  defp run_ms(plan, limits) do
    case get_in(plan.limits, ["max_run_seconds"]) do
      seconds when is_integer(seconds) and seconds > 0 -> min(seconds * 1000, limits.max_run_ms)
      _none -> limits.max_run_ms
    end
  end

  # A plan kept in its persistent term is read there again by the run's task, so starting the
  # task copies its version id, not the plan.
  defp held(%Plan{version_id: id} = plan) do
    case Plan.cached(id) do
      ^plan -> {:kept, id}
      _not_kept -> plan
    end
  end

  defp run({:kept, id}, input, ctx, meta, words, watcher),
    do: run(Plan.cached(id), input, ctx, meta, words, watcher)

  defp run(plan, input, ctx, meta, words, watcher) do
    Process.flag(:max_heap_size, %{size: words, kill: true, error_logger: false})
    started = System.monotonic_time(:millisecond)

    span = %{
      site_id: plan.site_id,
      workflow_id: plan.workflow_id,
      version_id: plan.version_id,
      run_key: ctx.key,
      start_key: ctx.start_key
    }

    :telemetry.span(@span, span, fn ->
      {outcome, answer} = Run.walk(plan, input, ctx)
      ended(plan, outcome, answer, meta, System.monotonic_time(:millisecond) - started)
      {outcome, Map.merge(span, %{outcome: outcome, steps: answer[:steps]})}
    end)

    Watcher.ended(watcher)
  end

  defp ended(plan, outcome, answer, meta, ms) do
    Stats.count(plan, outcome, ms)
    failed(outcome, plan, answer, meta)
    Stats.sample(plan, outcome, answer, meta)
    reply(meta.reply_to, outcome, answer)
  end

  defp failed(:ok, _plan, _answer, _meta), do: :ok

  defp failed(outcome, plan, answer, meta) do
    Triggers.unsee(meta.seen)
    Stats.failed(plan, outcome, answer, meta)
  end

  defp reply({pid, ref}, outcome, answer), do: send(pid, {ref, outcome, answer})
  defp reply(nil, _outcome, _answer), do: :ok

  defp teller(nil), do: nil
  defp teller(reply_to), do: &reply(reply_to, :answered, %{answer: &1})

  @doc """
  Starts a memory run as `start/3` does and waits for its answer: `{:answered, %{answer: map}}` as
  soon as an "Answer the caller" step is done, while the run goes on; else `{outcome, answer}` from
  `MishkaAutomation.Memory.Run.walk/3`; `{:timeout, ...}` or `{:cancelled, ...}` when its
  watcher stopped it, `{:crashed, %{error: sentence}}` when its task died otherwise (a step
  raised, it went past its memory); or `{:error, refusal}`. It waits on the run's own message
  or its end, never on a timer of its own: the watcher ends a run at its deadline.
  """
  @spec call(Plan.t(), map(), keyword()) ::
          {Run.outcome() | :answered | :crashed | :cancelled, map()} | {:error, refusal()}
  def call(%Plan{} = plan, input, opts \\ []) do
    ref = make_ref()
    here = Process.alias()

    said =
      case start(plan, input, Keyword.put(opts, :reply_to, {here, ref})) do
        {:ok, %{pid: pid}} -> await(ref, Process.monitor(pid))
        {:error, _reason} = refused -> refused
      end

    # What the run sends after its answer is dropped with the alias; one that came just before it is
    # taken out here.
    Process.unalias(here)
    dropped(ref)
    said
  end

  defp dropped(ref) do
    receive do
      {^ref, _outcome, _answer} -> dropped(ref)
    after
      0 -> :ok
    end
  end

  defp await(ref, monitor) do
    receive do
      {^ref, outcome, answer} ->
        Process.demonitor(monitor, [:flush])
        {outcome, answer}

      {:DOWN, ^monitor, :process, _pid, reason} ->
        receive do
          {^ref, outcome, answer} -> {outcome, answer}
        after
          0 -> down(Watcher.why(reason, false))
        end
    end
  end

  defp down(:timeout),
    do:
      {:timeout,
       %{error: gettext("The run took longer than it may, so it was stopped."), step: nil}}

  defp down(:cancelled), do: {:cancelled, %{error: gettext("The run was cancelled."), step: nil}}

  defp down(_crashed),
    do: {:crashed, %{error: gettext("The run stopped before it answered."), step: nil}}

  @doc """
  Collects the calling run task's garbage before it waits (a call out, a delay), so a run that
  waits holds its live data only, not what its steps before left on its heap: with 10,000 runs
  waiting at once, about a third of the memory. A step type that waits in a memory run calls it
  (`MishkaAutomation.StepType.Http`); a run that does not wait never pays for it.
  """
  @spec idle() :: true
  def idle, do: :erlang.garbage_collect()

  @doc """
  Closes this node to new memory runs and waits for those in flight to end, at most `ms` (the
  app's `:memory` `drain_ms`, 10,000 by default): answers how many still run. See "A deploy
  drains" in the moduledoc. The node stays closed; `MishkaAutomation.Memory.Admission.open/0`
  opens it again.
  """
  @spec drain(non_neg_integer()) :: non_neg_integer()
  def drain(ms \\ drain_ms()) do
    started = System.monotonic_time()
    :ok = Admission.close(self())
    running = Admission.in_flight(:node)
    :telemetry.execute(@drain ++ [:start], %{count: running}, %{})
    left = drained(running, ms)
    Admission.waited()

    receive do
      {Admission, :drained} -> :ok
    after
      0 -> :ok
    end

    duration = System.monotonic_time() - started
    :telemetry.execute(@drain ++ [:stop], %{duration: duration, left: left}, %{})
    left
  end

  defp drained(0, _ms), do: 0

  defp drained(_running, ms) do
    receive do
      {Admission, :drained} -> 0
    after
      ms -> Admission.in_flight(:node)
    end
  end

  @doc "How long a drain waits at most (the app's `:memory` `drain_ms`), in milliseconds."
  @spec drain_ms() :: non_neg_integer()
  def drain_ms,
    do: Keyword.get(Application.get_env(:mishka_automation, :memory, []), :drain_ms, 10_000)

  @doc "The last failures this node kept of `workflow_id` (`MishkaAutomation.Memory.Stats.failures/1`)."
  @spec failures(String.t()) :: [map()]
  defdelegate failures(workflow_id), to: Stats
end
