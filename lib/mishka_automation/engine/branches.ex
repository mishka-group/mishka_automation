# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Branches do
  @moduledoc """
  Runs the groups of a workflow that go side by side (ADR 0005): a "together" group (a `fan_out`
  step, one branch per step after it) and a "for each" group (a `for_each` step, one branch per
  item of its list, or one per count when it runs a fixed number of times, `times`, its items then
  1 to the count), each ending at its `join` step.

  ## Opening, at the fan-out (`open/2`)

  The run's cursor reaches the fan-out. It checks the limits (`max_items` for a list,
  the workflow's own `limits.max_steps` as a budget: the steps done so far plus every branch's steps, and
  `max_branches` for every gate of the run together), with the defaults and ceilings of the
  run's site as they are now (`MishkaAutomation.Settings.Defaults.get/1`): a site's lowered "Items in one
  loop" holds a run already going, even one whose group took the old value at publish. It opens
  the gate
  (the fan-out's own `MishkaAutomation.StepRun`, with its counters and the join's rule), and makes
  one `MishkaAutomation.Branch` row per branch in one bulk write: the first `max_parallel` (the
  gate's window) `ready`, the rest `pending`; each end starts the next pending one, under the
  gate's lock. The run then waits at the join; the ready branches' jobs are queued
  once its row says so (`MishkaAutomation.Resources.Changes.Advance`). An empty list joins at once
  with `[]`.

  ## A branch's job (`advance/2`)

  `:start` moves the branch to `running`, then its cursor walks with
  `MishkaAutomation.Engine.Walk` up to the join step: before each step a checkpoint reads that the
  branch still runs and its run has not ended; a piece runs under the scope
  `<scope>:g<gate visit>:<branch key>`, so a group a loop runs again keeps its rounds apart and
  two levels never share a key. The branch then ends with `:finish` (the gate counts it in that
  transaction), waits with `:park`, or stops when the checkpoint or a stale end says the gate
  skipped it.

  ## A group inside a group

  A branch that meets a fan-out opens a gate of its own (its `branch_id`), its children
  (`parent_id`, `depth` + 1) and parks at the join; the children's jobs are queued once it waits. A
  child reads what the run and the branches it stands in answered before it, as `steps.<id>`.
  That gate's close wakes it there (`:inner_gate_closed`), and it joins the way a run does. A
  transaction locks at most one gate, first; then that gate's branch rows; then one row above (the
  run or the parent branch). Work that goes down, cancelling the gates under a closing gate, runs
  after commit (`StepRun :cancel_gate` on `:open_gates_under`).

  ## The join (`join/2`)

  The gate's close wakes the run at its join step with the gate's id. The run records the join's
  step run, keeps a small reference as its output (`%{"$branches" => gate_id, "total" => …}`,
  resolved to the merged list by `MishkaAutomation.Engine.Data` when a later step reads it), counts
  its branches' steps as its own, and follows `ok`; when the gate closed as failed it follows
  `error` or fails with the first failed branch's error.

  A together group's branches each ran other steps, so the join also puts each branch's steps
  (`data["steps"]`) among its cursor's: a step after the group reads `steps.<a step inside>` as it
  reads any step (ADR 0011). It reads them from the branch rows it reads for the count anyway. A
  for-each's branches ran the same steps once per item, so theirs stay on the branch rows, and a
  step after the group reads them through `steps.<join>.output`. A group inside a branch joins into
  that branch's cursor, which its own group's join puts among the run's, at every depth.

  ## Telemetry

    * `[:mishka_cms, :automation_gate, :opened]` with `:site_id`, `:run_id`, `:gate_id`,
      `:step_id`; measurements `:total`, `:needed` and `:window`.
    * `[:mishka_cms, :automation_branch, :start | :stop | :exception]` around a branch's job,
      with `:site_id`, `:run_id`, `:gate_id`, `:branch_id`; `:stop` adds `:answer`: `:finished`,
      `:waiting`, `:yielded` or `:skipped`.
  """

  @behaviour MishkaAutomation.Engine.Walk

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomation.Engine.Helpers, only: [moved: 1, step_name: 1]
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Branch
  alias MishkaAutomation.Engine.{Advance, Chunks, Data, EndedOn, Lane, Limits, Lines, Piece, Walk}
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Resources.Changes.EnqueueBranch
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.StepRun
  alias MishkaAutomation.StepType.Condition
  alias MishkaAutomation.Workflow.{Definition, Parts}

  @groups ["fan_out", "for_each"]

  @doc """
  Opens the gate of the fan-out or for-each step the run's cursor is at, and its branches.
  Answers the cursor waiting at the join (with `:branches`, the ready ones, to queue), gone on
  past an empty join, or failed with a sentence.
  """
  @spec open(Walk.state()) :: term()
  def open(%{current: id} = state) do
    step = state.steps[id]
    visit = get_in(state.data, ["visits", id]) || 1

    with {:ok, join} <- join_of(state, step),
         rules = rules(join, state),
         {:ok, starts} <- starts(state, step),
         :ok <- within_items(step, starts, rules),
         :ok <- within_steps(state, step, starts),
         :ok <- within_branches(state, step, starts) do
      opened(starts, step, join, rules, visit, state)
    else
      {:error, message} -> Walk.fail(state, message)
    end
  end

  defp opened([], step, join, _rules, visit, state) do
    state
    |> Walk.put_in_data(["visits", step["id"]], visit)
    |> Walk.put_step(step["id"], "ok", nothing(state, step))
    |> Map.put(:current, join["id"])
    |> Walk.put_in_data(["visits", join["id"]], visit)
    |> Walk.put_step(join["id"], "ok", [])
    |> Walk.follow("ok")
  end

  defp opened(starts, step, join, rules, visit, state) do
    kept = kept(state, step, join, rules, starts, visit)

    [StepRun, Branch]
    |> Ash.transact(fn ->
      with {:ok, gate} <-
             open_gate(state, step, join, rules, visit, count(starts), map_size(kept)),
           do: {gate, open_branches!(state, gate, starts, kept)}
    end)
    |> moved()
    |> going(step, join, starts, visit, state)
  end

  # A path the run holds nothing at is told apart from a list that is empty.
  defp nothing(state, %{"settings" => %{"items" => path}}) when is_binary(path) do
    case Condition.read(state.owner.given(state), path) do
      nil -> %{"branches" => 0, "no_value" => path}
      _empty -> %{"branches" => 0}
    end
  end

  defp nothing(_state, _step), do: %{"branches" => 0}

  defp going(:stale, _step, _join, _starts, _visit, state), do: state.owner.over(state)

  defp going({:ok, {gate, branches}}, step, join, starts, visit, state) do
    report_opened(gate)
    :ok = Lines.gate_opened(state.run, step, gate)

    state
    |> Walk.put_in_data(["visits", step["id"]], visit)
    |> Walk.put_step(step["id"], "ok", %{"gate_id" => gate.id, "branches" => length(starts)})
    |> Map.put(:current, join["id"])
    |> Walk.put_in_data(["visits", join["id"]], visit)
    |> Map.put(:branches, Enum.filter(branches, &(&1.state == :ready)))
    |> state.owner.waiting()
  end

  defp join_of(state, step) do
    state.steps
    |> Map.values()
    |> Enum.find(&(&1["type"] == "join" and &1["group"] == step["group"]))
    |> case do
      nil ->
        {:error,
         plain("default", gettext_noop("\"{$step}\" has no join step to gather its branches."),
           step: step_name(step)
         )}

      join ->
        {:ok, join}
    end
  end

  defp starts(state, %{"type" => "fan_out", "id" => id}) do
    starts =
      state.edges
      |> Enum.filter(&(&1.from == id and &1.on == "ok"))
      |> Enum.map(&%{key: branch_key(&1.to), start: &1.to, item: nil})

    {:ok, starts}
  end

  defp starts(state, %{"type" => "for_each", "settings" => %{"times" => times}} = step)
       when is_integer(times) do
    case Walk.edge(state, step["id"], "ok") do
      nil -> {:ok, []}
      start -> {:ok, lane(state, step, Enum.to_list(1..times//1), start)}
    end
  end

  defp starts(state, %{"type" => "for_each", "id" => id} = step) do
    start = Walk.edge(state, id, "ok")
    path = step["settings"]["items"]
    given = state.owner.given(state)

    case Condition.read(given, path) do
      nil ->
        {:ok, []}

      items when is_list(items) and not is_nil(start) ->
        marks = Words.read_by(step, given)
        starts = lane(state, step, items, start)
        {:ok, Enum.map(starts, &%{&1 | item: Words.beside(&1.item, marks)})}

      items when is_list(items) ->
        {:ok, items(items, start)}

      _other ->
        {:error,
         plain("default", gettext_noop("\"{$step}\" goes through {$path}, which is not a list."),
           step: step_name(step),
           path: path
         )}
    end
  end

  # a branch that starts at a group inside the group is named after that group
  defp branch_key(to) do
    case String.split(to, Parts.made(), parts: 2) do
      [group, _made] -> group
      [step] -> step
    end
  end

  defp items(_items, nil), do: []

  defp items(items, start) do
    items
    |> Enum.with_index()
    |> Enum.map(fn {item, index} ->
      %{key: Integer.to_string(index), start: start.to, item: %{"value" => item}}
    end)
  end

  defp lane(state, step, items, start) do
    case Chunks.chunked?(state, step) do
      true -> Chunks.starts(items, start.to)
      false -> items(items, start)
    end
  end

  # how many items the branches hold: a chunk holds many
  defp count(starts), do: Enum.reduce(starts, 0, &(held(&1) + &2))

  defp held(%{chunk: true, item: %{"values" => values}}), do: length(values)
  defp held(_start), do: 1

  defp within_items(%{"type" => "for_each", "id" => id}, starts, %{max_items: max}) do
    case count(starts) do
      count when count > max ->
        {:error,
         plain(
           "default",
           gettext_noop("Step {$id} has {$count} items, more than the limit of {$max}."),
           id: id,
           count: count,
           max: max
         )}

      _within ->
        :ok
    end
  end

  defp within_items(_step, _starts, _limits), do: :ok

  defp within_steps(%{limits: %{max_steps: nil}}, _step, _starts), do: :ok

  defp within_steps(state, step, starts) do
    chain = chain_length(state, step)
    budget = state.steps_done + 1 + count(starts) * chain

    case budget <= state.limits.max_steps do
      true ->
        :ok

      false ->
        {:error,
         plain(
           "default",
           gettext_noop(
             "Step {$id} would make {$count} step runs, more than the limit of {$max}."
           ),
           id: step["id"],
           count: budget,
           max: state.limits.max_steps
         )}
    end
  end

  defp within_branches(_state, _step, []), do: :ok

  defp within_branches(state, step, starts) do
    defaults = Defaults.get(state.run.site_id)

    max =
      Defaults.clamp(
        state.limits.max_branches || defaults.groups.max_branches,
        :max_branches,
        defaults
      )

    made =
      Branch
      |> Ash.Query.for_read(:of_run, %{run_id: state.run.id}, state.opts)
      |> Ash.count!()

    case made + length(starts) <= max do
      true ->
        :ok

      false ->
        {:error,
         plain(
           "default",
           gettext_noop(
             "Step {$id} would make the run's branches {$count}, more than the limit of {$max}."
           ),
           id: step["id"],
           count: made + length(starts),
           max: max
         )}
    end
  end

  defp chain_length(_state, %{"type" => "fan_out"}), do: 1

  defp chain_length(state, step) do
    Enum.count(
      Map.values(state.steps),
      &(&1["group"] == step["group"] and &1["type"] not in ["for_each", "join"])
    )
  end

  # The join's settings hold its group's rules, frozen at publish; a ceiling, and the items limit
  # the run's site keeps now, are clamped here.
  defp rules(join, %{limits: limits, run: run}) do
    settings = join["settings"] || %{}
    defaults = Defaults.get(run.site_id)

    %{
      join: settings["join"] || "all",
      on_failure: settings["on_failure"] || "fail",
      count: settings["count"],
      options: %{
        "join" => settings["join_options"] || %{},
        "failure" => settings["failure_options"] || %{}
      },
      retry_only: get_in(settings, ["retry", "only"]) || "failed",
      max_parallel: bounded(settings, limits, :max_parallel, defaults),
      max_items: most_items(join, limits, run.site_id),
      time_limit: settings["time_limit_seconds"]
    }
  end

  @doc """
  How many items `max` step runs let through the for-each `groups` of a workflow's `steps` (as data):
  each step of a group runs once for each item, and every other step once.
  """
  @spec within_step_runs([map()], [String.t()], pos_integer()) :: integer()
  def within_step_runs(steps, groups, max) do
    inside =
      Enum.count(steps, &(&1["group"] in groups and &1["type"] not in ["for_each", "join"]))

    div(max - (Enum.count(steps) - inside), max(inside, 1))
  end

  @doc """
  How many items the group whose join step is `join` (as data) goes through at most, for a run of
  `site_id` whose workflow has `limits`: its own `max_items`, else the workflow's, else the app's,
  never over the ceiling or the site's "Items in one loop".
  """
  @spec most_items(map(), map(), String.t()) :: pos_integer()
  def most_items(join, limits, site_id) do
    (join["settings"] || %{})
    |> bounded(limits, :max_items, Defaults.get(site_id))
    |> site_items(site_id)
  end

  defp bounded(settings, limits, key, defaults) do
    value = settings[Atom.to_string(key)] || Map.get(limits, key) || defaults.groups[key]
    Defaults.clamp(value, key, defaults)
  end

  # A site's "Items in one loop" (`MishkaAutomation.Settings.SiteLimits`) is filled into a group at publish
  # and holds as a limit afterwards: lowered, it holds the runs already going too.
  defp site_items(value, site_id) do
    case MishkaCmsCore.Settings.get(Defaults.setting_keys().max_items, nil, site_id) do
      site when is_integer(site) and site > 0 -> min(value, site)
      _unset -> value
    end
  end

  # A group retried with `retry.only: failed` keeps what succeeded the round before, when that round
  # failed (its join's outcome, kept in the cursor's data, is `error`): those branches are written
  # as succeeded, with their output, and run no step again. A refused branch is not kept, so its
  # person is asked again. A round a loop sends the cursor back through after the group succeeded
  # runs whole, and so does a round that would keep every branch: it would have nothing to run
  # and its gate would never close.
  defp kept(_state, _step, _join, %{retry_only: "all"}, _starts, _visit), do: %{}
  defp kept(_state, _step, _join, _rules, _starts, 1), do: %{}

  defp kept(state, step, join, _rules, starts, visit) do
    case get_in(state.data, ["steps", join["id"], "outcome"]) do
      "error" -> kept_of(state, step, length(starts), visit - 1)
      _succeeded -> %{}
    end
  end

  defp kept_of(state, step, total, visit) do
    StepRun
    |> Ash.Query.for_read(
      :gate_at,
      %{run_id: state.run.id, step_id: step["id"], visit: visit},
      state.opts
    )
    |> Ash.read_one!()
    |> kept_branches(state, total)
  end

  defp kept_branches(nil, _state, _total), do: %{}

  defp kept_branches(gate, state, total) do
    Branch
    |> Ash.Query.for_read(:of_gate, %{gate_id: gate.id}, state.opts)
    |> Ash.read!()
    |> Enum.filter(&(&1.state == :succeeded and not &1.refused and &1.index < total))
    |> Map.new(&{&1.index, &1})
    |> some_left(total)
  end

  defp some_left(kept, total) when map_size(kept) < total, do: kept
  defp some_left(_every_branch, _total), do: %{}

  # The gate and its branches are written together, while the run they belong to is held open
  # (`MishkaAutomation.Resources.Changes.StillGoing`): a stop comes before both or closes both.
  defp open_gate(state, step, join, rules, visit, total, kept) do
    scope = state.owner.place(state).scope
    piece = %{run_id: state.run.id, scope: scope, step: step, visit: visit, attempt: 1}

    StepRun
    |> Ash.Changeset.for_create(
      :open_gate,
      %{
        run_id: state.run.id,
        branch_id: state.owner.place(state).branch_id,
        step_id: step["id"],
        type: step["type"],
        visit: visit,
        key: Piece.key(scope, step["id"], visit),
        execution_id: Piece.execution_id(piece),
        join_step_id: join["id"],
        branches_total: total,
        branches_needed: needed(rules, total),
        branches_ok: kept,
        window: rules.max_parallel,
        join: rules.join,
        on_failure: rules.on_failure,
        rule_options: rules.options,
        deadline_at: gate_deadline(rules.time_limit)
      },
      state.opts
    )
    |> Ash.create(upsert?: true, upsert_identity: :one_per_execution)
  end

  defp needed(%{join: join, count: count}, total) when is_integer(count) do
    case Plugins.fetch(:join_rules, join) do
      {:ok, module} -> if Plugins.values(module).counted, do: min(count, total), else: total
      :error -> total
    end
  end

  defp needed(_rules, total), do: total

  defp open_branches!(state, gate, starts, kept) do
    to_run = starts |> Enum.with_index() |> Enum.reject(&Map.has_key?(kept, elem(&1, 1)))
    ready = to_run |> Enum.take(gate.window) |> MapSet.new(&elem(&1, 1))

    starts
    |> Enum.with_index()
    |> Enum.map(fn {start, index} ->
      %{
        run_id: state.run.id,
        gate_id: gate.id,
        parent_id: gate.branch_id,
        depth: depth(state),
        deadline_at: earliest(gate.deadline_at, own_deadline(state)),
        index: index,
        key: start.key,
        scope: "#{state.owner.place(state).scope}:g#{gate.visit}:#{start.key}",
        item: start.item,
        current_step_id: start.start,
        chunk: Map.get(start, :chunk, false),
        state: if(MapSet.member?(ready, index), do: :ready, else: :pending)
      }
      |> keep(kept[index])
    end)
    |> Ash.bulk_create(
      Branch,
      :open,
      Keyword.merge(state.opts,
        return_records?: true,
        return_errors?: true,
        stop_on_error?: true,
        batch_size: 500,
        upsert?: true,
        upsert_identity: :one_per_index,
        upsert_fields: []
      )
    )
    |> opened_rows()
  end

  defp gate_deadline(seconds) when is_integer(seconds) and seconds > 0,
    do: DateTime.add(DateTime.utc_now(), seconds, :second)

  defp gate_deadline(_no_limit), do: nil

  defp earliest(nil, other), do: other
  defp earliest(other, nil), do: other
  defp earliest(one, other), do: if(DateTime.compare(one, other) == :gt, do: other, else: one)

  # A branch keeps its gate's limit and the one of the branch it sits in, never its run's: the run's
  # is read live (`deadline/1`), since it moves when time waiting for a person is not counted.
  defp own_deadline(%{branch: %{deadline_at: deadline}}), do: deadline
  defp own_deadline(_run_cursor), do: nil

  defp depth(%{branch: %{depth: depth}}), do: depth + 1
  defp depth(_run_cursor), do: 1

  defp keep(row, nil), do: row

  defp keep(row, branch),
    do:
      Map.merge(row, %{
        state: :succeeded,
        output: branch.output,
        steps_done: 0,
        data: Map.take(branch.data, ["branch_ended_on", "branch_touched"])
      })

  defp opened_rows(%Ash.BulkResult{status: :success, records: records}), do: records

  defp opened_rows(%Ash.BulkResult{errors: [error | _]}),
    do: raise(Ash.Error.to_error_class(error))

  defp report_opened(gate) do
    :telemetry.execute(
      [:mishka_cms, :automation_gate, :opened],
      %{total: gate.branches_total, needed: gate.branches_needed, window: gate.window},
      %{site_id: gate.site_id, run_id: gate.run_id, gate_id: gate.id, step_id: gate.step_id}
    )
  end

  @doc """
  The run's cursor is at its join, woken by the gate `gate_id`: records the join's step run,
  keeps the reference to the branches as its output, counts their steps (and, for a together
  group, puts what they answered among its own), and goes on by the gate's end.
  """
  @spec join(Walk.state(), String.t()) :: term()
  def join(state, gate_id) do
    gate =
      Ash.get!(
        StepRun,
        gate_id,
        [load: [:branch_steps, :branch_ends, :branch_touched]] ++ state.opts
      )

    skipped = gate.branches_total - gate.branches_ok - gate.branches_failed

    output = %{
      Data.branches() => gate.id,
      "total" => gate.branches_total,
      "ok" => gate.branches_ok,
      "approved" => gate.branches_ok - gate.branches_refused,
      "refused" => gate.branches_refused,
      "failed" => gate.branches_failed,
      "skipped" => skipped
    }

    answered = answered(gate, state)

    data =
      state.data
      |> Map.update("steps", answered, &Map.merge(&1, answered))
      |> Limits.in_groups(gate.branch_steps)

    state = %{state | steps_done: state.steps_done + gate.branch_steps, data: data}
    joined(gate.closed_as, gate, output, marked(state, gate))
  end

  # The group's mark, when it closed well and a branch of it ended on what nothing followed.
  defp marked(state, %{closed_as: :succeeded, type: type} = gate) do
    kept = if type == "for_each", do: :first, else: :all
    data = EndedOn.group(state.data, state.current, gate.branch_ends, gate.branches_total, kept)
    %{state | data: data}
  end

  defp marked(state, _failed),
    do: %{state | data: EndedOn.clear(state.data, state.current)}

  # What the steps of a together group's branches answered. Each branch ran other steps, so their ids
  # never clash; a for-each's branches ran the same steps, so theirs stay behind the gate.
  defp answered(%{type: "fan_out", id: gate_id}, state) do
    Branch
    |> Ash.Query.for_read(:of_gate, %{gate_id: gate_id}, state.opts)
    |> Ash.Query.select([:data])
    |> Ash.read!()
    |> Enum.reduce(%{}, &Map.merge(&2, &1.data["steps"] || %{}))
  end

  defp answered(_for_each, _state), do: %{}

  defp joined(:succeeded, gate, output, %{current: id} = state) do
    attributes = %{state: :succeeded, outcome: "ok", output: output}

    Walk.record_step(state, attributes, fn joined ->
      :ok = Lines.gate_closed(state.run, state.steps[id], joined, gate)

      state
      |> Walk.put_step(id, "ok", output, Words.of_branches(gate.branch_touched))
      |> Walk.follow("ok")
    end)
  end

  defp joined(_failed, gate, output, %{current: id} = state) do
    message = failure(gate, state)
    attributes = %{state: :failed, outcome: "error", output: output, error: message}

    Walk.record_step(state, attributes, fn joined ->
      :ok = Lines.gate_closed(state.run, state.steps[id], joined, gate)
      state = Walk.put_step(state, id, "error", output, Words.of_branches(gate.branch_touched))

      case {Walk.edge(state, id, "error"), gate.closed_reason} do
        {nil, _reason} -> Walk.fail(state, message)
        {edge, :timed_out} -> past_retries(state, edge)
        {_edge, _reason} -> Walk.follow(state, "error")
      end
    end)
  end

  # A group that ran out of time is not tried again: running it again would only spend the same
  # time. Past its catch step, the cursor goes straight to the fallback.
  defp past_retries(state, %{to: to}) do
    case {state.steps[to]["type"], Walk.edge(state, to, "ok")} do
      {"caught", %{exhausted_to: fallback}} when is_binary(fallback) -> Walk.jump(state, fallback)
      _plain -> Walk.follow(state, "error")
    end
  end

  defp failure(%{closed_reason: :timed_out}, _state),
    do: gettext("The group's time limit passed.")

  defp failure(gate, state) do
    Branch
    |> Ash.Query.for_read(:first_failed, %{gate_id: gate.id}, state.opts)
    |> Ash.read_one!()
    |> failed_sentence(gate)
  end

  defp failed_sentence(%{key: key, error: error}, _gate),
    do: plain("default", gettext_noop("Branch {$key} failed: {$error}"), key: key, error: error)

  defp failed_sentence(nil, %{branches_refused: refused} = gate) when refused > 0,
    do:
      plain(
        "default",
        gettext_noop(
          "Too few were approved: {$approved} of {$total} approved, {$needed} needed ({$refused} refused)."
        ),
        approved: gate.branches_ok - refused,
        total: gate.branches_total,
        needed: gate.branches_needed,
        refused: refused
      )

  defp failed_sentence(nil, _gate), do: gettext("Too few branches succeeded.")

  @doc """
  Runs one branch's job: answers `:finished`, `:waiting`, `:yielded` or `:skipped`. `queue` as
  `MishkaAutomation.Engine.Advance.run/3`.
  """
  @spec advance(Branch.t(), term(), String.t() | nil) ::
          :finished | :waiting | :yielded | :skipped
  def advance(branch, actor, queue \\ nil) do
    opts = [actor: actor, tenant: branch.site_id, context: %{private: %{ash_oban?: true}}]

    metadata = %{
      site_id: branch.site_id,
      run_id: branch.run_id,
      gate_id: branch.gate_id,
      branch_id: branch.id
    }

    :telemetry.span([:mishka_cms, :automation_branch], metadata, fn ->
      answer = walk(branch, queue, opts)
      if answer == :skipped, do: Advance.forget_again(branch.run_id, opts)
      {answer, Map.put(metadata, :answer, answer)}
    end)
  end

  defp walk(branch, queue, opts) do
    :ok = Advance.safe!()

    with {:ok, branch} <- start(branch, opts),
         {:ok, run} <- MishkaAutomation.get_run(branch.run_id, opts),
         {:ok, definition} <- Advance.definition(run, opts) do
      branch |> state(run, definition, opts) |> Map.put(:queue, queue) |> lane_walk()
    else
      :stale ->
        :skipped

      {:error, message} when is_binary(message) ->
        finish(bare(branch, opts), :failed, nil, message)

      {:error, _not_found} ->
        :skipped
    end
  end

  defp lane_walk(%{branch: %{chunk: true}} = state) do
    case Chunks.run(state, &check/1) do
      :skipped ->
        :skipped

      {final, output, done, {ends, marks}} ->
        data = state.data |> EndedOn.items(ends) |> Words.of_branch(marks)

        finish(
          %{state | steps_done: state.steps_done + done, data: data},
          final,
          output,
          nil
        )
    end
  end

  defp lane_walk(state), do: Walk.walk(state)

  defp bare(branch, opts),
    do: %{
      branch: branch,
      opts: opts,
      data: branch.data,
      current: branch.current_step_id,
      steps_done: branch.steps_done
    }

  defp start(branch, opts) do
    branch
    |> Ash.Changeset.for_update(:start, %{}, opts)
    |> Ash.update()
    |> moved()
  end

  defp state(branch, run, definition, opts) do
    dumped = Definition.dump(definition)

    %{
      owner: __MODULE__,
      run: with_parents(run, branch, opts),
      branch: branch,
      opts: opts,
      limits: definition.limits,
      steps: Map.new(dumped["steps"], &{&1["id"], &1}),
      edges: definition.edges,
      data: branch.data,
      trigger: Data.trigger(definition, run.start_key),
      current: branch.current_step_id,
      steps_done: branch.steps_done,
      started_ms: System.monotonic_time(:millisecond),
      last: nil
    }
  end

  # The run as a branch reads it: with what the branches it stands in answered before they opened its
  # gate, the closest one's answer last. They are parked at that gate's join, so nothing changes them
  # meanwhile; one read per level, none for a branch of the run itself.
  defp with_parents(run, %{parent_id: nil}, _opts), do: run

  defp with_parents(run, branch, opts) do
    steps = Map.merge(run.data["steps"] || %{}, above(branch, opts))
    %{run | data: Map.put(run.data, "steps", steps)}
  end

  defp above(%{parent_id: nil}, _opts), do: %{}

  defp above(%{parent_id: id}, opts) do
    parent =
      Branch
      |> Ash.Query.for_read(:read, %{}, opts)
      |> Ash.Query.filter(id == ^id)
      |> Ash.Query.select([:data, :parent_id])
      |> Ash.read_one!()

    parent
    |> above(opts)
    |> Map.merge(parent.data["steps"] || %{})
  end

  @impl Walk
  def check(state) do
    Branch
    |> Ash.Query.for_read(:live, %{id: state.branch.id}, state.opts)
    |> Ash.exists?()
    |> live()
  end

  defp live(true), do: :go
  defp live(false), do: {:stop, :skipped}

  @impl Walk
  def own("join", %{current: id, data: %{"resume" => %{"step_id" => id} = resume}} = state) do
    case resume["payload"] do
      %{"gate_id" => gate_id} -> {:done, join(state, gate_id)}
      _other -> {:done, finish(marked(state), :succeeded, state.last, nil)}
    end
  end

  def own("join", state), do: {:done, finish(marked(state), :succeeded, state.last, nil)}
  def own(type, state) when type in @groups, do: {:done, open(state)}

  def own(_type, _state), do: :walk

  @impl Walk
  def given(%{run: run, branch: branch, data: data} = state) do
    steps = Map.merge(run.data["steps"] || %{}, data["steps"] || %{})

    Words.given(
      %{
        "steps" => Data.resolve(steps, state.opts),
        "input" => run.input,
        "trigger" => state.trigger,
        "run" => Data.run(run),
        "item" => branch.item && branch.item["value"],
        "index" => branch.index
      },
      run.data,
      branch.item
    )
  end

  @impl Walk
  def place(%{branch: branch}), do: %{scope: branch.scope, branch_id: branch.id}

  @impl Walk
  def progress!(state) do
    state.branch
    |> Ash.Changeset.for_update(:progress, cursor(state), state.opts)
    |> Ash.update()
    |> moved()
    |> progressed(state)
  end

  defp progressed({:ok, branch}, state), do: %{state | branch: branch}
  defp progressed(:stale, state), do: state

  @impl Walk
  def deadline(%{branch: branch, run: run}), do: earliest(branch.deadline_at, run.deadline_at)
  def deadline(%{run: run}), do: run.deadline_at

  @impl Walk
  def timed_out(state) do
    StepRun
    |> Ash.Query.for_read(:gate, %{id: state.branch.gate_id}, state.opts)
    |> Ash.read_one!()
    |> time_out(state)
  end

  # Carrying on means the group never fails the run: it hands on what it has (owner's answer 3)
  defp timed_out_as({:ok, rule}),
    do: if(rule.info().chain == :skip, do: :succeeded, else: :failed)

  defp timed_out_as(:error), do: :failed

  defp time_out(nil, _state), do: :skipped

  defp time_out(gate, state) do
    closed_as = gate.on_failure |> then(&Plugins.fetch(:failure_rules, &1)) |> timed_out_as()

    gate
    |> Ash.Changeset.for_update(
      :close_gate,
      %{closed_as: closed_as, closed_reason: :timed_out},
      state.opts
    )
    |> Ash.update()

    :telemetry.execute([:mishka_cms, :automation_group, :timed_out], %{}, %{
      site_id: gate.site_id,
      run_id: gate.run_id,
      gate_id: gate.id,
      closed_as: closed_as
    })

    :skipped
  end

  @impl Walk
  def yielded(state) do
    state = progress!(state)
    lane = Lane.of_step(state.steps[state.current])
    EnqueueBranch.enqueue([state.branch], state.opts[:actor], successor: true, lane: lane)
    :yielded
  end

  @impl Walk
  def asked(state) do
    state.run
    |> Ash.Changeset.for_update(:ask, %{}, state.opts)
    |> Ash.update!()

    state
  end

  @impl Walk
  def waiting(state) do
    state.branch
    |> Ash.Changeset.for_update(:park, cursor(state), state.opts)
    |> Ash.Changeset.after_action(fn _changeset, branch -> parked(branch, state) end)
    |> Ash.update()
    |> moved()
    |> answer(:waiting)
  end

  @impl Walk
  def over(_state), do: :skipped

  @impl Walk
  def ended(state, nil), do: finish(marked(state), :succeeded, state.last, nil)
  def ended(state, message), do: finish(state, :failed, nil, message)

  @doc """
  A person refused a step of the branch with no pipe for that answer: the branch ends as it did,
  with what it had, marked `refused` (a join rule such as `approvals` counts it against the
  group), and its gate decides for the group. Only the run's own cursor stops the run.
  """
  @impl Walk
  def stopped(state, _reason),
    do: finish(Map.put(state, :refused, true), :succeeded, state.last, nil)

  defp marked(%{branch: branch} = state),
    do: %{state | data: EndedOn.branch(state.data, branch.key, state.current)}

  defp finish(state, final, output, error) do
    attributes =
      %{state | data: Words.of_branch(state.data, Words.of_steps(state.data["steps"]))}
      |> cursor()
      |> Map.merge(%{
        state: final,
        output: wrap(output),
        error: error,
        refused: Map.get(state, :refused, false)
      })

    state.branch
    |> Ash.Changeset.for_update(:finish, attributes, state.opts)
    |> Ash.update()
    |> moved()
    |> answer(:finished)
  end

  defp cursor(state),
    do: %{data: state.data, current_step_id: state.current, steps_done: state.steps_done}

  defp wrap(nil), do: nil
  defp wrap(output) when is_map(output), do: output
  defp wrap(output), do: %{"value" => output}

  # A branch that opened a gate of its own queues its children only as it waits, and a child run that
  # ended while its job walked wakes it (`MishkaAutomation.Engine.Subflow.wake_ended/3`): in the
  # transaction that parks it, so a server killed here leaves no branch that nobody wakes.
  defp parked(branch, state) do
    :ok = EnqueueBranch.enqueue(Map.get(state, :branches, []), state.opts[:actor])

    :ok =
      MishkaAutomation.Engine.Subflow.wake_ended(branch.site_id, branch.run_id, branch.id)

    {:ok, branch}
  end

  defp answer({:ok, _branch}, answer), do: answer
  defp answer(:stale, _answer), do: :skipped
end
