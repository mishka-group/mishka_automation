# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Chunks do
  @moduledoc """
  The chunk lane of a for-each (ADR 0005 point 5): a body that cannot wait runs its items in
  chunks of #{50}, one `MishkaAutomation.Branch` per chunk, and each step of the body as one
  `Jido.Durable` execution running a `map` over the chunk's items (on_error `:collect_errors`).
  So 1000 items of two steps are 40 Durable runs, not 2000; a crash repeats at most one step of
  one chunk, each item with its own stable key.

  ## Which bodies

  `chunked?/2`: every step between the for-each and its join has a step type that never waits
  (`waits: false`) and runs in the work lane (`MishkaAutomation.Engine.Lane`), one attempt (`retry.max_attempts` 1: a pause between tries is a wait), nothing
  that must not repeat (`MishkaAutomation.StepType.repeat/2`: a stop of the server runs a chunk's step
  again for every item), no group inside, no step the level gate would hold for a person or the site's blocklist refuses (`Walk.level_gate/2`), and no step whose Guard asks a person to look at it (`Walk.review/1`); the level gate's
  join and failure rules are the core's. Anything else runs one branch per item.

  ## What it gives up

  No waiting inside a chunk: when the workflow's level is lowered while it runs and its next step
  would wait for a person now (`Walk.asks_now/2`, one small select a step), that step fails for every
  item with why. The join's count is checked between chunks, not between items; a
  failed item is failed at once.

  ## Step plugins, per item

  The step plugins (`MishkaAutomation.Engine.Hooks`) are asked for every item, with its index and
  value: before the map, a plugin may stop one item, which fails with its sentence and is never
  handed to the step type (the item still goes into the map, so the map's input is the same if the
  chunk runs again); after the map, each answered item is told to the plugins after the step,
  and each failed one to those on error. No plugin call reads the database, so an item costs the
  same queries with them. The chunk's branch keeps its items' outcomes in
  `output["items"]`, which `MishkaAutomation.Engine.Data` expands in the merged list. The journal
  gets one line per step of a chunk, never one per item (`MishkaAutomation.Engine.Lines`). The
  step's own step run is settled when its map ends: succeeded, or failed when an item failed, so
  it stops counting against its site's "steps at once" (`MishkaAutomation.Engine.Limits`).

  ## Who the items act as

  Every item is handed its run's site and the person who started the run, read once for the
  chunk's job (`MishkaAutomation.Engine.Walk.with_actor/1`) and lent to the map's items
  (`MishkaAutomation.Engine.Actor.lend/3`): no item reads a row to find them.

  ## Telemetry

  `[:mishka_cms, :automation_chunk, :step]` after each step of a chunk, with `:run_id`,
  `:branch_id` and `:step_id`; measurements `:items`, `:failed`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]
  alias MishkaAutomation.{Plugins, StepType}

  alias Jido.Flow.Ref
  alias MishkaAutomation.Engine

  alias MishkaAutomation.Engine.{
    Data,
    EndedOn,
    Hooks,
    Lines,
    Needs,
    Origin,
    Piece,
    StepChecks,
    Walk
  }

  alias MishkaAutomation.Guard.{Floor, Words}
  alias MishkaAutomation.Trust.Gate

  import MishkaAutomation.Engine.Helpers, only: [step_name: 2]

  @size 50
  @core_rules [{"all", "fail"}, {"all", "continue"}, {"count", "fail"}, {"count", "continue"}]

  @flow Jido.Flow.new!(%{
          name: "automation_chunk",
          components: [
            %{
              kind: :map,
              name: "items",
              collection: Ref.input(:items),
              action: MishkaAutomation.Engine.Step,
              params: %{
                type: Ref.item(:type),
                settings: Ref.item(:settings),
                data: Ref.item(:data),
                context: Ref.item(:context)
              },
              on_error: :collect_errors
            }
          ],
          output: %{items: Ref.result("items")}
        })

  @doc "How many items one chunk holds."
  @spec size() :: pos_integer()
  def size, do: @size

  @doc "Whether the for-each `step`'s body runs in chunks (see the moduledoc)."
  @spec chunked?(map(), map()) :: boolean()
  def chunked?(state, %{"group" => group} = step) do
    body =
      state.steps
      |> Map.values()
      |> Enum.filter(&(&1["group"] == group and &1["id"] != step["id"] and &1["type"] != "join"))

    rules =
      {get_in(join(state, group), ["settings", "join"]) || "all",
       get_in(join(state, group), ["settings", "on_failure"]) || "fail"}

    lane = get_in(join(state, group), ["settings", "lane"]) || "auto"

    lane == "auto" and body != [] and rules in @core_rules and all_plain?(state, body)
  end

  defp all_plain?(state, body) do
    now = state |> Walk.with_blocks() |> Walk.with_level_now()
    Enum.all?(body, &plain?(now, &1)) and not may_hold?(state, body)
  end

  defp may_ask?(step, site_id),
    do: Floor.hold(step, Gate.of(step, site_id), site_id) != :never

  # A step that may ask a person once it read words from outside, where such words are or a step brings them.
  defp may_hold?(state, body) do
    Enum.any?(body, &may_ask?(&1, state.run.site_id)) and
      (Words.everything(state.run.data || %{}) != [] or Words.everything(state.data) != [] or
         Enum.any?(body, &Words.door?/1))
  end

  defp join(state, group),
    do: state.steps |> Map.values() |> Enum.find(&(&1["type"] == "join" and &1["group"] == group))

  defp plain?(state, step) do
    case Plugins.fetch(:step_types, step["type"]) do
      {:ok, module} ->
        not Map.get(Plugins.values(module), :waits, false) and
          Plugins.values(module).lane == :work and
          step["type"] not in ["fan_out", "for_each"] and
          get_in(step, ["retry", "max_attempts"]) == 1 and
          StepType.repeat(step, state.run.site_id) != :unsafe and
          Walk.level_gate(state, step) not in [:ask, :blocked] and
          unheld?(step)

      :error ->
        false
    end
  end

  # Nothing the step may wait on: no need, no check, no look of a person.
  defp unheld?(step),
    do: Needs.of_step(step, nil) == [] and StepChecks.of(step) == [] and is_nil(Walk.review(step))

  @doc "The chunks of a for-each's items, as `{key, start, item}` for `Engine.Branches`."
  @spec starts([term()], String.t()) :: [map()]
  def starts(items, start) do
    items
    |> Enum.with_index()
    |> Enum.chunk_every(@size)
    |> Enum.with_index()
    |> Enum.map(fn {chunk, n} ->
      %{
        key: "c#{n}",
        start: start,
        item: %{"values" => Enum.map(chunk, &elem(&1, 0)), "from" => elem(hd(chunk), 1)},
        chunk: true
      }
    end)
  end

  @doc """
  Walks every item of a chunk's branch to the join, a step at a time, each step one Durable map.
  Answers the branch's end: `{state, output, steps_done, {ends, marks}}`, `ends` the items that ended on an
  outcome nothing follows (`MishkaAutomation.Engine.EndedOn`) and `marks` those of words from outside its
  items read, or `:skipped` when its gate or run went away between two steps.
  """
  @spec run(map(), (map() -> :go | {:stop, term()})) ::
          {:succeeded | :failed, map(), non_neg_integer(), {[map()], [Words.mark()]}} | :skipped
  def run(state, check) do
    %{"values" => values, "from" => from} = state.branch.item

    cursors =
      values
      |> Enum.with_index(from)
      |> Enum.map(fn {value, index} ->
        %{
          index: index,
          value: value,
          current: state.branch.current_step_id,
          steps: %{},
          last: nil,
          status: :open,
          error: nil,
          ended_on: nil,
          touched: [],
          done: 0
        }
      end)

    walk(cursors, Walk.with_actor(state), check)
  end

  defp walk(cursors, state, check) do
    case Enum.filter(cursors, &(&1.status == :open)) do
      [] ->
        finish(cursors)

      open ->
        state |> check.() |> next(open, cursors, state, check)
    end
  end

  defp next({:stop, _answer}, _open, _cursors, _state, _check), do: :skipped

  defp next(:go, open, cursors, state, check) do
    id = open |> hd() |> Map.fetch!(:current)

    case step(state, id, Enum.filter(open, &(&1.current == id))) do
      :over -> :skipped
      stepped -> cursors |> Enum.map(&Map.get(stepped, &1.index, &1)) |> walk(state, check)
    end
  end

  defp step(state, id, cursors) do
    step = state.steps[id]
    run_steps = Data.resolve(state.run.data["steps"] || %{}, state.opts)
    durable_id = "#{state.branch.scope}:#{id}:chunk"
    step_run = record!(state, id, durable_id)
    blocked = Walk.blocked_now(state, step)
    refused = if(blocked, do: blocked.reason, else: Walk.asks_now(state, step))

    items =
      Enum.map(cursors, fn cursor ->
        key = Piece.key("#{state.branch.scope}:#{cursor.index}", id, 1)

        data =
          Words.given(
            %{
              "steps" => Map.merge(run_steps, cursor.steps),
              "input" => state.run.input,
              "trigger" => state.trigger,
              "run" => Data.run(state.run),
              "item" => cursor.value,
              "index" => cursor.index
            },
            state.run.data,
            state.branch.item
          )

        context = %{
          run_id: state.run.id,
          site_id: state.run.site_id,
          actor_id: state.run.started_by_id,
          origin: state.run |> Origin.of_run() |> Origin.marked(Words.read_by(step, data)),
          step_id: id,
          visit: 1,
          key: key,
          group_budgets: step["group_budgets"],
          sandbox: state.run.sandbox || nil,
          trial: MishkaAutomation.Engine.Trial.of(state.run),
          stand_in: MishkaAutomation.Engine.Walk.stand_in(state.run, step)
        }

        {stop, settings} =
          state.run
          |> Hooks.before_run(step, step_run, given(cursor, data, context, state))
          |> before(step)

        %{
          type: step["type"],
          settings: settings,
          data: data,
          context: Map.put(context, :stop, refused || stop)
        }
      end)

    results =
      state
      |> durable!(durable_id, items)
      |> Enum.zip_with(Enum.zip(cursors, items), fn result,
                                                    {cursor, %{data: data, context: context}} ->
        told(result, state.run, step, step_run, given(cursor, data, context, state))
      end)

    failed = Enum.count(results, &match?(%{status: :error}, &1))
    ended = Map.merge(gate(blocked), %{state: settled(failed), ran_ms: 0})

    with {:ok, _settled} <- Walk.settle(state, step_run, ended) do
      :ok = Lines.chunk_step(state.run, step, state.branch, length(items), failed)

      :telemetry.execute(
        [:mishka_cms, :automation_chunk, :step],
        %{items: length(items), failed: failed},
        %{
          run_id: state.run.id,
          branch_id: state.branch.id,
          step_id: id
        }
      )

      [cursors, results, items]
      |> Enum.zip_with(fn [cursor, result, %{data: data}] ->
        {cursor.index, moved(cursor, result, state, {id, Words.read_by(step, data)})}
      end)
      |> Map.new()
    end
  end

  defp durable!(state, durable_id, items) do
    :ok = Engine.ensure_started()

    signal =
      Jido.Signal.new!("mishka.automation.chunk", %{items: items},
        source: "/mishka/automation",
        id: durable_id
      )

    {:ok, _status} =
      Engine.Actor.lend(state.run.id, state.run_actor, fn ->
        Jido.Durable.start(Engine.instance(), @flow, signal,
          id: durable_id,
          exec_opts: [max_attempts: 1, max_concurrency: 10]
        )
      end)

    {:ok, ref} = Jido.Durable.ref(Engine.instance(), durable_id)
    {:ok, %{items: results}} = Jido.Durable.result(Engine.instance(), ref)
    results
  end

  # What a plugin around the step is handed of one item: its place and value, and what the step is.
  defp given(cursor, data, context, state),
    do: %{
      item: %{index: cursor.index, value: cursor.value},
      input: data,
      context: Engine.Step.given(context, state.run_actor)
    }

  # The plugins before the step may stop an item, or change what the step is set to for it.
  defp before(:go, step), do: {nil, step["settings"]}
  defp before({:go, %{settings: settings}}, _step), do: {nil, settings}
  defp before({:stop, sentence}, step), do: {sentence, step["settings"]}

  # The plugins after the step read each item's answer (one that raises fails the item); those on
  # error hear each failed item, a stopped one too.
  defp told(
         %{status: :ok, value: %{outcome: outcome, output: output}} = result,
         run,
         step,
         step_run,
         given
       ) do
    output = MishkaAutomation.Shapes.to_data(output)

    case Hooks.after_run(run, step, step_run, outcome, output, given) do
      :ok ->
        result

      {:ok, %{output: changed}} ->
        put_in(result, [:value, :output], changed)

      {:stop, message} ->
        told(%{status: :error, error: %{message: message}}, run, step, step_run, given)
    end
  end

  defp told(%{status: :error, error: error} = result, run, step, step_run, given) do
    :ok = Hooks.on_error(run, step, step_run, error_message(error), given.item)
    result
  end

  defp told(result, _run, _step, _step_run, _given), do: result

  defp error_message(%{"message" => message}) when is_binary(message), do: message
  defp error_message(error), do: Piece.message(error)

  # The rule that refused the step for every item, for the rule's count and drawer.
  defp gate(%{pattern: pattern}), do: %{level_gate: :blocked, blocked_by: pattern}
  defp gate(nil), do: %{}

  defp settled(0), do: :succeeded
  defp settled(_failed), do: :failed

  # one step run per step of a chunk: its Durable execution, for the page and the cleanup
  defp record!(state, id, durable_id) do
    facts = Gate.of(state.steps[id], state.run.site_id)

    MishkaAutomation.StepRun
    |> Ash.Changeset.for_create(
      :record,
      %{
        run_id: state.run.id,
        branch_id: state.branch.id,
        step_id: id,
        type: state.steps[id]["type"],
        visit: 1,
        attempt: 1,
        key: durable_id,
        execution_id: durable_id,
        risk_kind: Gate.kind(facts),
        risk_class: facts.risk_class
      },
      state.opts
    )
    |> Ash.create!(upsert?: true, upsert_identity: :one_per_execution)
  end

  defp moved(
         cursor,
         %{status: :ok, value: %{outcome: outcome, output: output} = value},
         state,
         {id, read}
       ) do
    output = MishkaAutomation.Shapes.to_data(output)
    marks = Words.of_answer(state.steps[id], read, output, nil, Words.told(value))
    answer = Words.kept_on(%{"outcome" => outcome, "output" => output}, marks)

    cursor = %{
      cursor
      | steps: Map.put(cursor.steps, id, answer),
        last: output,
        touched: Words.union(cursor.touched, Words.of(marks)),
        done: cursor.done + 1
    }

    case Walk.edge(state, id, outcome) do
      nil ->
        %{cursor | status: :ok, ended_on: ended_on(state, cursor, id, outcome)}

      %{to: to} ->
        if(state.steps[to]["type"] == "join",
          do: %{cursor | status: :ok},
          else: %{cursor | current: to}
        )
    end
  end

  defp moved(cursor, %{status: :ok}, state, {id, _read}),
    do: %{
      cursor
      | status: :failed,
        error:
          plain("default", gettext_noop("{$step} waited, which a chunk cannot do."),
            step: step_name(state.steps, id)
          )
    }

  defp moved(cursor, %{status: :error, error: error}, state, {id, read}) do
    message = error_message(error)
    marks = Words.of_answer(state.steps[id], read, %{"error" => message})

    %{
      cursor
      | status: :failed,
        touched: Words.union(cursor.touched, Words.of(marks)),
        error:
          plain("default", gettext_noop("{$step} failed: {$error}"),
            step: step_name(state.steps, id),
            error: message
          )
    }
  end

  # The item's end when it ended on an outcome nothing follows, or nil when nothing was lost.
  defp ended_on(state, %{index: index}, id, outcome) do
    if EndedOn.unseen?(state, id, outcome),
      do: %{"key" => Integer.to_string(index), "step" => id, "outcome" => outcome}
  end

  defp finish(cursors) do
    entries =
      Enum.map(cursors, fn cursor ->
        %{
          "key" => Integer.to_string(cursor.index),
          "status" => if(cursor.status == :ok, do: "ok", else: "failed"),
          "output" => cursor.last,
          "error" => cursor.error
        }
      end)

    final = if Enum.any?(cursors, &(&1.status == :failed)), do: :failed, else: :succeeded
    ends = for %{ended_on: %{} = ended} <- cursors, do: ended
    marks = Enum.reduce(cursors, [], &Words.union(&2, &1.touched))
    {final, %{"items" => entries}, Enum.sum_by(cursors, & &1.done), {ends, marks}}
  end
end
