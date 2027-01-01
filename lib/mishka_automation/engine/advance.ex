# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Advance do
  @moduledoc """
  Moves a run as far as it can go in one job (ADR 0004): it walks the run's cursor with
  `MishkaAutomation.Engine.Walk` until the run finishes, fails, or waits, and answers the
  attributes the `:advance` action writes last: the run's state, and its end. A person's step
  refused with no pipe for that answer stops the run (`cancelled`, #30).

  As the cursor's owner it writes the run's progress (`:progress`: its data, current step, steps
  done) when the cursor takes an edge, marks the run `asked` when a step waits for a person, and
  stops a run that reached its limit of step runs (`MishkaAutomation.Engine.Limits.step_runs/1`).

  A `fan_out` or `for_each` step opens its group's branches (`MishkaAutomation.Engine.Branches`)
  and the run waits at the group's join; the gate's close wakes it there, and the join goes on by
  the gate's end.

  ## Telemetry

  `[:mishka_cms, :automation_advance, :start | :stop | :exception]` around one job, with
  `:site_id`, `:run_id` and `:workflow_id`; `:stop` adds the `:state` it goes on to write and
  `:steps_done`. A run that ended meanwhile keeps its own state (ADR 0047).
  The walker's events are in `MishkaAutomation.Engine.Walk`.
  """

  @behaviour MishkaAutomation.Engine.Walk

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomation.Engine.Helpers, only: [moved: 1]
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Engine.{Branches, Data, EndedOn, Lane, Limits, Lines, StepChecks, Walk}
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Workflow.Definition

  @side_by_side ["fan_out", "for_each"]

  @doc """
  Runs `run` as far as it goes, and answers the attributes to write on it. `queue` is the one its job came
  from, which says what steps it may run (`MishkaAutomation.Engine.Lane`); without one it runs every step.
  """
  @spec run(MishkaAutomation.Run.t(), term(), String.t() | nil) :: map()
  def run(run, actor, queue \\ nil) do
    metadata = %{site_id: run.site_id, run_id: run.id, workflow_id: run.workflow_id}

    :telemetry.span([:mishka_cms, :automation_advance], metadata, fn ->
      attributes = advance(run, actor, queue)

      {attributes,
       Map.merge(metadata, %{
         state: attributes.state,
         steps_done: Map.get(attributes, :steps_done)
       })}
    end)
  end

  defp advance(run, actor, queue) do
    :ok = safe!()
    opts = [actor: actor, tenant: run.site_id, context: %{private: %{ash_oban?: true}}]
    :ok = first_job(run)

    case definition(run, opts) do
      {:ok, definition} -> run |> state(definition, opts) |> Map.put(:queue, queue) |> Walk.walk()
      {:error, message} -> %{state: :failed, error: message, finished_at: DateTime.utc_now()}
    end
  end

  @doc """
  Says in the journal of the run `run_id` that its server stopped while the cursor of the run, or of its branch
  `branch_id`, was at work (`MishkaAutomation.Engine.Restart.run/3`), once for each `key`. Three reads, on this rare path.
  """
  @spec server_stopped(String.t(), String.t() | nil, String.t(), keyword()) :: :ok
  def server_stopped(run_id, branch_id, key, opts) do
    run = MishkaAutomation.get_run!(run_id, opts)

    step_run =
      MishkaAutomation.StepRun
      |> Ash.Query.for_read(:of_run, %{run_id: run_id}, opts)
      |> Ash.Query.filter(state == :running)
      |> cursor(branch_id)
      |> Ash.Query.sort(inserted_at: :desc)
      |> Ash.read_first!()

    Lines.server_stopped(run, at_work(run, step_run, opts), step_run, key)
  end

  defp cursor(query, nil), do: Ash.Query.filter(query, is_nil(branch_id))
  defp cursor(query, branch_id), do: Ash.Query.filter(query, branch_id == ^branch_id)

  defp at_work(_run, nil, _opts), do: nil

  defp at_work(run, %{step_id: id}, opts) do
    with {:ok, definition} <- definition(run, opts),
         {:ok, step} <- step_of(definition, id),
         do: step,
         else: ({:error, _gone} -> nil)
  end

  defp first_job(%{state: :queued} = run), do: Lines.run_started(run)
  defp first_job(_run), do: :ok

  @doc false
  @spec safe!() :: :ok
  def safe! do
    case MishkaAutomation.Engine.Limits.check() do
      :ok -> :ok
      {:error, reason} -> raise ArgumentError, "Automation refuses to run jobs: " <> reason
    end
  end

  @doc """
  Moves a run that has not started yet (`queued`) to begin at `step_id` instead of its first step:
  "Run again from this step" makes a new run with the steps before it kept in its data, then calls
  this, in the same transaction, before its job can run. The steps before `step_id` are not run.

  It is not a round sent back: the loop cap (`loops.default`), which a person's "ask for
  changes" counts (`MishkaAutomation.Engine.Walk`), is not asked and its count not moved. The
  journal says "Started again from {step}".
  """
  @spec resume_at(MishkaAutomation.Run.t(), String.t(), keyword()) ::
          {:ok, MishkaAutomation.Run.t()} | {:error, String.t()}
  def resume_at(%{state: :queued} = run, step_id, opts) do
    opts = Keyword.merge(opts, tenant: run.site_id, context: %{private: %{ash_oban?: true}})

    with {:ok, definition} <- definition(run, opts),
         {:ok, step} <- step_of(definition, step_id) do
      visits = get_in(run.data, ["visits", step_id]) || 0

      data =
        run.data
        |> Map.drop(["resume", "ended_on"])
        |> Map.update("visits", %{step_id => visits + 1}, &Map.put(&1, step_id, visits + 1))
        |> Map.update("attempts", %{step_id => 1}, &Map.put(&1, step_id, 1))

      moved =
        run
        |> Ash.Changeset.for_update(:progress, %{data: data, current_step_id: step_id}, opts)
        |> Ash.update!()

      :ok = Lines.run_restarted(moved, step)
      {:ok, moved}
    end
  end

  def resume_at(_run, _step_id, _opts),
    do: {:error, gettext("Only a run that has not started yet can begin at another step.")}

  defp step_of(definition, step_id) do
    case Enum.find(Definition.dump(definition)["steps"], &(&1["id"] == step_id)) do
      nil -> {:error, plain("default", gettext_noop("The run has no step {$id}."), id: step_id)}
      step -> {:ok, step}
    end
  end

  @doc "The definition a run follows: its version's, or the draft a sandbox run keeps."
  @spec definition(MishkaAutomation.Run.t(), keyword()) ::
          {:ok, Definition.t()} | {:error, String.t()}
  def definition(%{version_id: nil, definition: stored}, _opts), do: build(stored)

  def definition(%{version_id: id}, opts) do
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
      owner: __MODULE__,
      run: run,
      opts: opts,
      limits: definition.limits,
      steps: Map.new(dumped["steps"], &{&1["id"], &1}),
      edges: definition.edges,
      data: run.data,
      trigger: Data.trigger(definition, run.start_key),
      current: run.current_step_id || Definition.start(definition, run.start_key).id,
      started_ms: System.monotonic_time(:millisecond),
      steps_done: run.steps_done,
      asked: run.asked
    }
  end

  @impl Walk
  def check(%{over: true} = state), do: {:stop, over(state)}

  def check(state) do
    case Limits.step_runs(state) do
      max when state.steps_done >= max ->
        said = gettext_noop("The run reached its limit of {$max} steps.")
        {:stop, Walk.fail(state, plain("default", said, max: max))}

      _within ->
        :go
    end
  end

  @impl Walk
  def own(type, state) when type in @side_by_side, do: {:done, Branches.open(state)}

  def own("join", %{current: id, data: %{"resume" => %{"step_id" => id} = resume}} = state) do
    case resume["payload"] do
      %{"gate_id" => gate_id} -> {:done, Branches.join(state, gate_id)}
      _other -> :walk
    end
  end

  def own(_type, _state), do: :walk

  @impl Walk
  def given(%{data: data, run: run, opts: opts} = state) do
    Words.given(
      %{
        "steps" => Data.resolve(data["steps"] || %{}, opts),
        "input" => run.input,
        "trigger" => state.trigger,
        "run" => Data.run(run)
      },
      data
    )
  end

  @impl Walk
  def place(%{run: run}), do: %{scope: run.id, branch_id: nil}

  @impl Walk
  def progress!(state) do
    state.run
    |> Ash.Changeset.for_update(
      :progress,
      Map.delete(attributes(state, %{}), :asked),
      state.opts
    )
    |> Ash.update()
    |> moved()
    |> progressed(state)
  end

  defp progressed({:ok, run}, state), do: %{state | run: run}
  defp progressed(:stale, state), do: Map.put(state, :over, true)

  @doc """
  The run ended while its job worked: the state it answers is refused by `:advance` as any other
  would be, so the row stays as the end left it and the job ends quietly.
  """
  @impl Walk
  def over(state) do
    :ok = forget_again(state.run.id, state.opts)
    attributes(state, %{state: :cancelled})
  end

  @doc """
  Deletes the Durable records of the run `run_id` once more when it ended and they were deleted
  before a piece of it, still at work then, left its own (`MishkaAutomation.Run :forget_again`).
  """
  @spec forget_again(String.t(), keyword()) :: :ok
  def forget_again(run_id, opts) do
    case MishkaAutomation.get_run(run_id, opts) do
      {:ok, %{state: state, pieces_forgotten_at: %DateTime{}} = run}
      when state in [:succeeded, :failed, :cancelled] ->
        run |> Ash.Changeset.for_update(:forget_again, %{}, opts) |> Ash.update!()
        :ok

      _going ->
        :ok
    end
  end

  @impl Walk
  def asked(state), do: %{state | asked: true}

  @impl Walk
  def deadline(%{run: run}), do: run.deadline_at

  @impl Walk
  def timed_out(state), do: Walk.fail(state, gettext("The run reached its time limit."))

  @impl Walk
  def yielded(state),
    do:
      state
      |> attributes(%{state: :running})
      |> Map.put(:yield, Lane.of_step(state.steps[state.current]))

  @impl Walk
  def waiting(state),
    do: state |> attributes(%{state: :waiting}) |> Map.merge(Map.take(state, [:branches]))

  @impl Walk
  def ended(state, nil), do: finished(:succeeded, nil, state)
  def ended(state, message), do: finished(:failed, message, state)

  @doc """
  A person refused the run's step and nothing follows that answer: the run is stopped
  (`cancelled`), with the reason as its error, which the One run page shows under "Why".
  """
  @impl Walk
  def stopped(state, reason),
    do: attributes(state, %{state: :cancelled, error: reason, finished_at: DateTime.utc_now()})

  defp finished(final, error, state),
    do:
      attributes(state, %{
        state: final,
        error: error,
        warned: final == :succeeded and warned?(state),
        finished_at: DateTime.utc_now()
      })
      |> Map.put(:teach, teaches?(state))

  # What its checks had repaired may be a lesson (`MishkaAutomation.Learning.RunRepairs`): said with no query, so
  # a run without a check queues nothing.
  defp teaches?(%{run: %{sandbox: true}}), do: false

  defp teaches?(%{steps: steps}),
    do: Enum.any?(steps, fn {_id, step} -> StepChecks.of(step) != [] end)

  # It ended on an outcome nothing follows, went on over a check that did not pass, or its last step wrote its
  # line as a warning or an error.
  defp warned?(%{data: data, steps: steps, current: current}),
    do:
      EndedOn.any?(data) or StepChecks.open?(data) or
        wrote_warning?(steps[current], data["steps"][current])

  defp wrote_warning?(%{"type" => "flow.log"}, %{"output" => %{"level" => level}}),
    do: level in ["warn", "error"]

  defp wrote_warning?(_step, _answer), do: false

  # The `:advance` action writes these over the run it loaded at the job's start, and Ash writes
  # only what differs from that row: a value the cursor moved away from (with `:progress`) and
  # back to would stay as the last progress wrote it. A job that progressed writes its end once
  # more, over the row as progress left it.
  defp attributes(%{progressed: true} = state, final) when not is_map_key(state, :over) do
    state |> Map.delete(:progressed) |> progress!() |> attributes(final)
  end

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
end
