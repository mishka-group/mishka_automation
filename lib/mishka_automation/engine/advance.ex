# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Advance do
  @moduledoc """
  Moves a run as far as it can go in one job (ADR 0004): it runs the current step as a piece
  (`MishkaAutomation.Engine.Piece`), follows the edge its outcome names, and goes on until the run
  finishes, fails, or waits.

  ## What it writes, and when

    * A `MishkaAutomation.StepRun` for each piece before it runs, settled after.
    * The run's progress (`:progress`: its data, current step, steps done) after each step, so a
      page follows it live and a job that is run again starts where this one stopped. Running a
      piece again returns its saved answer, so a repeat never runs a step twice.
    * A `MishkaAutomation.Wait` when the run must wait: for a timer, for a person, or before the
      next attempt of a step that failed (with its backoff, doubled for each attempt).

  It answers the attributes the `:advance` action writes last: the run's state, and its end.

  ## Rules on the way

    * A step's outcome follows the one edge with that `on`; with none, the run has succeeded.
    * A failed step is tried again up to its `retry.max_attempts`; then it follows its `error`
      edge, or the run fails with the step's error.
    * An edge with `max_visits` is taken at most that many times; one more fails the run.
    * A run makes at most `limits.max_steps` step runs.
    * A `fan_out` or `for_each` step fails the run with a clear error: the engine runs one step
      at a time until branches land (#12), and taking one branch, or the items' steps once,
      would be wrong without saying so.

  Its writes are the engine's own: they carry AshOban's private context, which only those actions'
  policies accept (`AshOban.Checks.AshObanInteraction`).

  ## Telemetry

    * `[:mishka_cms, :automation_advance, :start | :stop | :exception]` around one job, with
      `:site_id`, `:run_id` and `:workflow_id`; `:stop` adds the run's `:state` and `:steps_done`.
    * `[:mishka_cms, :automation_wait, :opened]` when a run starts to wait, with `:site_id`,
      `:run_id`, `:step_id`, `:kind` and `:purpose`; measurement `:wait_ms`, the time until it
      ends by itself (0 when it has no time).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Engine.Piece
  alias MishkaAutomation.Shapes
  alias MishkaAutomation.Workflow.Definition

  @side_by_side ["fan_out", "for_each"]

  @doc "Runs `run` as far as it goes, and answers the attributes to write on it."
  @spec run(MishkaAutomation.Run.t(), term()) :: map()
  def run(run, actor) do
    metadata = %{site_id: run.site_id, run_id: run.id, workflow_id: run.workflow_id}

    :telemetry.span([:mishka_cms, :automation_advance], metadata, fn ->
      attributes = advance(run, actor)

      {attributes,
       Map.merge(metadata, %{
         state: attributes.state,
         steps_done: Map.get(attributes, :steps_done)
       })}
    end)
  end

  defp advance(run, actor) do
    opts = [actor: actor, tenant: run.site_id, context: %{private: %{ash_oban?: true}}]

    case definition(run, opts) do
      {:ok, definition} -> run |> state(definition, opts) |> step()
      {:error, message} -> failed(message)
    end
  end

  defp definition(%{version_id: nil, definition: stored}, _opts), do: build(stored)

  defp definition(%{version_id: id}, opts) do
    case MishkaAutomation.get_version(id, opts) do
      {:ok, version} -> build(version.definition)
      {:error, _error} -> {:error, gettext("The version this run is pinned to is gone.")}
    end
  end

  defp build(stored) do
    case Definition.builder(stored) do
      {:ok, definition} -> {:ok, definition}
      {:error, _errors} -> {:error, gettext("The workflow this run follows no longer builds.")}
    end
  end

  defp state(run, definition, opts) do
    dumped = Definition.dump(definition)

    %{
      run: run,
      opts: opts,
      limits: definition.limits,
      steps: Map.new(dumped["steps"], &{&1["id"], &1}),
      edges: definition.edges,
      data: run.data,
      current: run.current_step_id || Definition.start(definition).id,
      steps_done: run.steps_done,
      asked: run.asked
    }
  end

  defp step(%{steps_done: done, limits: %{max_steps: max}} = state) when done >= max,
    do: failed(gettext("The run reached its limit of %{max} steps.", max: max), state)

  defp step(%{current: id} = state), do: side_by_side(state.steps[id]["type"], state)

  defp side_by_side(type, %{current: id} = state) when type in @side_by_side do
    message =
      gettext("Step %{id} runs steps side by side or for each item, which runs cannot do yet.",
        id: id
      )

    failed(message, state)
  end

  defp side_by_side(_type, %{current: id} = state) do
    visit = get_in(state.data, ["visits", id]) || 1
    attempt = get_in(state.data, ["attempts", id]) || 1

    state
    |> put_in_data(["visits", id], visit)
    |> put_in_data(["attempts", id], attempt)
    |> run_step(visit, attempt)
  end

  defp run_step(%{current: id, data: data, run: run} = state, visit, attempt) do
    step = Map.fetch!(state.steps, id)
    given = data |> Map.take(["steps"]) |> Map.put("input", run.input)

    piece = %{
      run_id: run.id,
      step: step,
      visit: visit,
      attempt: attempt,
      data: given,
      resume: resume(data["resume"], id, visit),
      timeout_ms: step["timeout_seconds"] * 1000
    }

    step_run = record!(state, piece)
    answered(Piece.run(piece), step_run, piece, state)
  end

  defp resume(%{"step_id" => id, "visit" => visit, "payload" => payload}, id, visit), do: payload
  defp resume(_resume, _id, _visit), do: nil

  defp answered({:done, %{outcome: outcome, output: output}}, step_run, piece, state) do
    settle!(state, step_run, %{
      state: :succeeded,
      outcome: outcome,
      output: Shapes.to_data(output)
    })

    state
    |> put_step(piece.step["id"], outcome, Shapes.to_data(output))
    |> follow(outcome)
  end

  defp answered({:wait, %{until: until}}, step_run, piece, state) do
    settle!(state, step_run, %{state: :waiting})
    open_wait!(state, piece, %{kind: :timer, until: until})
    waiting(state)
  end

  defp answered({:wait, %{decision: decision}}, step_run, piece, state) do
    settle!(state, step_run, %{state: :waiting})

    open_wait!(state, piece, %{
      kind: :decision,
      until: decision.expires_at,
      decision: Shapes.to_data(decision)
    })

    waiting(%{state | asked: true})
  end

  defp answered({kind, message}, step_run, piece, state) when kind in [:failed, :uncertain] do
    settle!(state, step_run, %{state: :failed, error: message})
    retry = piece.step["retry"]
    again(piece.attempt < retry["max_attempts"], retry, message, piece, state)
  end

  defp again(true, retry, _message, piece, state) do
    delay = retry["backoff_seconds"] * Integer.pow(2, piece.attempt - 1)
    until = DateTime.add(DateTime.utc_now(), delay, :second)
    state = put_in_data(state, ["attempts", piece.step["id"]], piece.attempt + 1)
    open_wait!(state, piece, %{kind: :timer, until: until, purpose: :retry})
    waiting(state)
  end

  defp again(false, _retry, message, piece, state) do
    id = piece.step["id"]

    case edge(state, id, "error") do
      nil -> failed(gettext("Step %{id} failed: %{message}", id: id, message: message), state)
      _edge -> state |> put_step(id, "error", %{"error" => message}) |> follow("error")
    end
  end

  defp follow(%{current: id} = state, outcome), do: take(edge(state, id, outcome), state)

  defp take(nil, state), do: finished(:succeeded, nil, state)

  defp take(edge, state) do
    key = "#{edge.from}>#{edge.to}:#{edge.on}"
    taken = (get_in(state.data, ["edges", key]) || 0) + 1
    over(edge.max_visits && taken > edge.max_visits, edge, key, taken, state)
  end

  defp over(true, edge, _key, _taken, state),
    do:
      failed(
        gettext("The loop from %{from} to %{to} reached its limit.",
          from: edge.from,
          to: edge.to
        ),
        state
      )

  defp over(_within, edge, key, taken, state) do
    visit = (get_in(state.data, ["visits", edge.to]) || 0) + 1

    state =
      state
      |> put_in_data(["edges", key], taken)
      |> put_in_data(["visits", edge.to], visit)
      |> put_in_data(["attempts", edge.to], 1)
      |> Map.put(:current, edge.to)

    progress!(state)
    step(state)
  end

  defp edge(state, from, on), do: Enum.find(state.edges, &(&1.from == from and &1.on == on))

  defp put_step(state, id, outcome, output) do
    state
    |> put_in_data(["steps", id], %{"outcome" => outcome, "output" => output})
    |> Map.update!(:data, &Map.delete(&1, "resume"))
    |> Map.update!(:steps_done, &(&1 + 1))
  end

  defp put_in_data(state, [group, key], value) do
    data = Map.update(state.data, group, %{key => value}, &Map.put(&1, key, value))
    %{state | data: data}
  end

  defp waiting(state) do
    state
    |> Map.update!(:data, &Map.delete(&1, "resume"))
    |> attributes(%{state: :waiting})
  end

  defp finished(final, error, state),
    do: attributes(state, %{state: final, error: error, finished_at: DateTime.utc_now()})

  defp failed(message), do: %{state: :failed, error: message, finished_at: DateTime.utc_now()}
  defp failed(message, state), do: finished(:failed, message, state)

  defp attributes(state, final) do
    Map.merge(
      %{
        data: state.data,
        current_step_id: state.current,
        steps_done: state.steps_done,
        asked: state.asked
      },
      final
    )
  end

  defp record!(state, piece) do
    MishkaAutomation.StepRun
    |> Ash.Changeset.for_create(
      :record,
      %{
        run_id: piece.run_id,
        step_id: piece.step["id"],
        type: piece.step["type"],
        visit: piece.visit,
        attempt: piece.attempt,
        key: Piece.key(piece.run_id, piece.step["id"], piece.visit),
        execution_id: Piece.execution_id(piece)
      },
      state.opts
    )
    |> Ash.create!(upsert?: true, upsert_identity: :one_per_execution)
  end

  defp settle!(state, step_run, attributes) do
    step_run
    |> Ash.Changeset.for_update(
      :settle,
      Map.put(attributes, :finished_at, DateTime.utc_now()),
      state.opts
    )
    |> Ash.update!()
  end

  defp open_wait!(state, piece, attributes) do
    wait =
      MishkaAutomation.Wait
      |> Ash.Changeset.for_create(
        :open,
        Map.merge(attributes, %{
          run_id: piece.run_id,
          step_id: piece.step["id"],
          visit: piece.visit
        }),
        state.opts
      )
      |> Ash.create!()

    :telemetry.execute(
      [:mishka_cms, :automation_wait, :opened],
      %{wait_ms: wait_ms(wait.until)},
      %{
        site_id: wait.site_id,
        run_id: wait.run_id,
        step_id: wait.step_id,
        kind: wait.kind,
        purpose: wait.purpose
      }
    )

    wait
  end

  defp wait_ms(nil), do: 0
  defp wait_ms(until), do: max(DateTime.diff(until, DateTime.utc_now(), :millisecond), 0)

  defp progress!(state) do
    state.run
    |> Ash.Changeset.for_update(:progress, Map.delete(attributes(state, %{}), :asked), state.opts)
    |> Ash.update!()
  end
end
