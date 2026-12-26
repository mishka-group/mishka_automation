# 17. A workflow may run in memory: one task a run, counted in and watched

Issue #142 (2026-12-11). Amends ADR 4 and ADR 5 point 4: a step of a memory workflow is not a
Durable execution and keeps no row.

## Why

A durable step costs about a hundred queries and half a second (ADR 4). A webhook that maps a
payment event in three steps needs its answer in milliseconds, thousands at once, and nobody reads
a journal row for each. `Jido.Exec.run/4`, the runtime Jido ships for this, compiles the Flow and
starts a scope, a supervisor and two tasks on every call: 10,000 at once took 22.8 s, and a plain
function call a step in a task took 0.73 s.

## The decision

1. **A second run mode, chosen by the workflow and frozen in the version.** `limits.run_mode` is
   `durable` or `memory`. A memory run writes no `Run`, `StepRun`, `Wait` or `Signal` row, queues
   no job and starts no Durable execution. It is off for a site until a master names the site
   (`automation.memory.sites`, picked by name on Automation's Settings page, ADR 19).
2. **One temporary task a run, under `Memory.Runs`**, a `PartitionSupervisor` of
   `Task.Supervisor`s with no `max_children`. The task walks the version's plan and calls each
   step type's `run/2` itself. Nothing links to it but its supervisor. A run that waits (an HTTP
   call, a delay) runs a garbage collection first (`Memory.idle/0`), so ten thousand held runs keep
   about 14 KB each.
3. **Admission is counted in the caller, never asked of a process.** A start takes a place in the
   workflow's (`memory_at_once`), the site's and the node's count and the site's starts a second
   (ETS counters; the node's count and its gate are `:atomics`), and gives them back at once when
   one is full. There is no queue: a full limit answers `429` with the limit's name, or, when the
   workflow says `on_full: "spill"`, starts the same call as a durable run. A refused call may come
   again with the same event id.
4. **A watcher gives the place back.** The caller writes the run down in the node's table and
   tells the partition's `Memory.Watcher`, which monitors the task. On `:DOWN` it releases the
   place and counts how the run ended (`:normal`, `:crashed`, `:timeout`, `:cancelled`,
   `:shutdown`); at the run's deadline it ends it. A run never cleans up after itself. A caller
   notes each place it takes until its run is written down; the Keeper's minute tick gives back
   the places of the notes whose caller died meanwhile (`Admission.reconcile/0`) and tells
   `[:admission, :reconciled]` with the drift. A recount of the runs in flight was not chosen: it
   races the starts in flight.
5. **One supervisor, the table owner first.** `Memory.Supervisor` is `rest_for_one`:
   `Memory.Keeper` owns the tables and counters; if it dies, the runs die with it and start from
   zero. Its last child warms the plans once the host's repo runs (`Memory.Warm`): a host may start
   Automation before its repo, and a mix task starts it with none, so it waits for the repo and
   gives up quietly, never crashing.
6. **A version's plan is a persistent term, put once and erased late.** It holds the built
   settings and what each step type prepared (`prepared/1`, the parsed Lua chunk). A superseded plan
   is erased a minute after it was retired, one a tick, because each erase scans every process.
7. **What may run in memory is said in one place**, `Memory.Plan.findings/3`, for the Audit, the
   publish and the start: no step that waits for a person, no group, no schedule or signal start,
   no step type with `repeat: :ours` (the outbox needs the settle transaction). A step is handed
   its origin (ADR 15) and its deadline. A call out is made at most once from our side; its key is
   built from the caller's event id.
8. **A control is a saved state every node reads, or a command every node hears.** A site's
   memory state (a setting) and a workflow's (`memory_state`) are `on`, `paused` or `durable`; the
   strictest holds at the next start. Paused refuses new starts (a webhook answers `503` with
   `Retry-After`), durable starts them as durable runs; runs in flight finish. Each node reads the
   saved value through its gate row or its trigger cache, dropped on the change's notice, and tells
   `[:gate, :changed]`. "Stop what is in flight" is a broadcast each node's Keeper acts on: each
   run's watcher stops it with `{:shutdown, :cancelled}` and counts it as cancelled, even one that
   ended before the watcher saw it. Each press is a `MemoryAction` row (who, why, before and
   after, how many stopped) and a line of the activity log; a press of the state already kept
   writes nothing. Counters are a node's own. A workflow's own memory limits (`on_full`,
   `keep_failures`, `keep_failure_input`, `sample_every`) are pressed the same way on "How it
   runs" (#163), but into its draft's `limits.memory`, so they hold from its next publish, as
   every other part of a version does. The draft's revision does not move; the builder's stamp
   also carries a mark of the limits its session read, so a save that left them alone keeps the
   workflow's, one that changed them in the Code view saves the person's, and one that changed
   them over newer ones the form saved is refused as stale. A sampled run is
   a `Run` row with `mode: :memory`, which the Runs page's "How it ran" filter keeps, and "How it
   runs" links to them.
9. **A site taken off the memory sites runs its memory workflows durable.** Its gate reads
   `:off`, and a trigger starts the call as a durable run, as in the durable state
   (`Memory.spills?/2`), rather than refusing every call until a person changes each workflow.
   Only a switch to memory is refused there: a memory workflow's other settings still save, and
   its "How it runs" says it runs durable until memory runs are on again. A start that runs
   durable instead is counted as spilled, never as refused.
10. **A deploy drains.** As Oban's queues stop (ADR 0086), the node's gate closes (`:draining`,
    which a spilling workflow starts durable) and waits for the count to reach zero,
    `memory.drain_ms` or the end of Oban's grace.
11. **The dashboard reads what the nodes send.** Each node's Keeper sends each busy site's level
    (runs in flight, starts a second, each workflow's counts in the last minute) on
    `automation:memory:<site>:level` each second, and one level of zeros when a site goes quiet.
    The Control room's Memory runs part adds every node's last level up and updates each row's
    numbers without drawing the row again; a row a node stops naming goes back to nothing, and a
    row shows its site's state when that holds over its own. The numbers are the last minute's
    and slide: a flush keeps the minute before, weighed by how much of it is still in the last 60
    seconds, and each run lands in a run time bucket in the same counter write, from which p50
    and p99 are read (`Memory.Stats.percentile/2`). Each node also sends its own numbers on
    `automation:memory:nodes` (`Memory.Nodes`), read by the master's Servers tab, whose presses
    close or open that node's gate (not saved) or stop its runs. The numbers go only where they
    are drawn: the Control room sends each row's to the rows its table's last read drew, and a
    workflow page hands its own to its open tab, which draws them in "How it runs"; that panel
    also follows its site's memory settings live.
12. **A CMS event of a memory workflow starts its run with no read.** Each node keeps a site's
    listening triggers of each event for 30 seconds, renewed by one caller, forgotten on any change
    of a trigger or a workflow of the site.
13. **Each server's cap is a master's setting, read from a persistent term.** A master keeps it
    in Settings, Memory runs (`automation.memory.node_at_once`, every server), never above the
    app's `ceilings.memory_at_once_node`, which holds while none is kept (`Memory.NodeCap`). A
    start and the Keeper's numbers each second read it from a persistent term, put again only
    when the setting changes (each node's Keeper hears `setting:updated`); before the core's
    settings are loaded it answers the ceiling. A site's share (`memory_share` percent, the most a
    site may hold and the Limits row's max) is a share of the cap in force, so a lower server cap
    lowers every site's at once.

## The owner's answers (2026-12-11)

1. **A connection in memory: yes.** A connection's opened secret is kept in node memory only:
   never written anywhere, kept out of telemetry and logs, and cleared on every node when the
   connection changes or is deleted, or a workflow moves to another project or owner (a PubSub
   notice). A memory HTTP step may so sign in through a connection, and obeys its "Who may use it"
   (unattended runs, projects, owner) as a durable one does. Its calls a minute are counted for
   the whole cluster (ADR 0049). Its last use and a refusal on `401` are written off the hot path, one batched write per
   connection on the Keeper's minute tick; its calls are sampled as runs are (one answered call in
   `sample_every`, up to twenty refused or failed calls a minute). A workflow deleted between a
   call and the minute's write loses that minute's sampled calls of it.
2. **Paused memory refuses the call** with `503` and `Retry-After`; "Move to durable" is the way to
   keep taking calls meanwhile.
3. **`before_run` plugins** are skipped in memory, and the Audit warns (`memory_pipeline`) when a
   site has one.

## Consequences

- A node stop loses the runs in flight, up to a minute of counts, the failure ring and the dedupe
  table. The workflow's "How it runs" says so before a person chooses memory.
- A second walker exists. One table of graphs runs in both modes and must end the same
  (`both_modes_test.exs`).
- Caps held for a node until 2026-12-23. A workflow's, a site's and its starts a second hold for
  the whole cluster now, with no caller changed (ADR 0049); a node's own cap is that node's.
- A step's `before_run` plugins do not run in memory; the Audit says so.
- The CMS event taps are registered as ephemeral installer plugins
  (`MishkaInstaller.Event.Event.ephemeral?/1`), since a tap's module lives only in a node's
  memory: a node that starts after a stop or a crash drops the taps it no longer holds with a
  debug line instead of a warning, and taps again (#161).
- Not chosen: `Jido.Exec.run` a run (measured, 20 times too slow); a GenStage or Broadway lane (a
  stream's shape, #143; a caller wants its own answer); a pool of run workers (a queue in front
  of work that needs none); a sweep that looks for dead runs (late, and O(n) a second); ETS for
  plans (a copy a run); `jobs`, `safetyvalve` or `sbroker` (each asks one process for a place).
- Tests: `test/mishka_automation/memory/`, `test/mishka_automation_web/control/memory_test.exs`,
  `test/mishka_automation_web/triggers/memory_webhook_test.exs`.

## Evidence

`test/mishka_automation/memory/bench_test.exs` (tag `:scale`, run by hand), 2026-12-11, on a
loaded machine (load average about 22); the pure-step throughput is measured again on a quiet one:

| Measure | Value |
|---|---|
| In flight at once (four sites of 2,500, three steps, the third held) | 10,000, none refused |
| Let go to answer | p50 16 ms, p99 36 ms |
| Memory over idle at the peak | +160 MB (131 MB the runs', 14 KB each) |
| Queries while starting | 0 |
| Leftovers after | 0 processes, counters at zero |
| One `:persistent_term.erase/1` with 10,000 in flight | 7–150 µs |
| One bump of the node's count | ETS about 110 ns, `:atomics` about 45 ns |
| Pure steps | 30,164 runs a second quiet; 12,000–21,000 under load |
