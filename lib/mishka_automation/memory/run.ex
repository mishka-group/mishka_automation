# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Run do
  @moduledoc """
  One memory run (#142, ADR 0017): walks a `MishkaAutomation.Memory.Plan` in the task it was
  started in, calling each step type's `run/2` with the settings the plan built, and ends. It
  writes no row, queues no job and starts no Durable execution.

  It follows the rules of the durable walker (`MishkaAutomation.Engine.Walk`) a memory run can
  keep:

    * a step's outcome follows the edge with that `on`; with none, the run has ended, `:ok`;
    * a failed step is tried again at once, at most twice in all
      (`MishkaAutomation.Memory.Plan.retries/0`), unless it said another try fails the same way
      or a repeat of it is unsafe (`MishkaAutomation.StepType.repeat/1`); then it follows its
      `error` edge, or the run fails with its error;
    * an edge with `max_visits` is taken at most that many times; one more goes to its
      `exhausted_to`, ends the run when it says `ends_at_cap`, or fails it;
    * a step reads `input`, `steps`, `trigger` and `round` (how many times it ran in this run),
      and a step that keeps its rounds (`keep_rounds`) keeps each under `rounds`;
    * a step that asks to wait until a time (Wait) sleeps in the task when that is within the
      site's `memory.max_delay_ms` and the run's time left, and is called again with `:resume`;
      any other wait fails it;
    * a step that answers `effects:` (one of a type whose effects are delivered after the run,
      `repeat: :ours`) fails it, since a memory run has no transaction to keep them in: never
      dropped silently;
    * before each step the run's deadline and its `max_steps` are read; past either, it ends as
      `:timeout` or `:over_budget`.

  A step is handed the context a durable one is (`MishkaAutomation.Engine.Step.given/2`): the
  run's key as `:run_id`, `:step_id`, `:visit`, its stable key `"<run>:<step>:<visit>"` as
  `:key` (so a call that sends it lets the other side drop a repeat), `:site_id`, the person it
  acts as (`:actor`), `:memory` (`true`), where its writes come from (`:origin`, the workflow,
  the run's key and the depth of the event that started it, `MishkaAutomation.Engine.Origin`, so a
  memory step that writes through Ash cannot start an endless chain) and the run's `:deadline`
  (a monotonic millisecond), which a call out keeps to.

  `walk/3` answers `{outcome, answer}`: `:ok` with the last step's output, `:failed`,
  `:timeout` or `:over_budget` with the sentence, and the step it ended at. The first "Answer the
  caller" step (`MishkaAutomation.StepType.Answer`) it finishes is told at once through
  `ctx.answer`, a function of what the caller gets, and the run goes on.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Engine.{Origin, Piece}
  alias MishkaAutomation.Guard.{Floor, Words}
  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.Plan
  alias MishkaAutomation.StepType
  alias MishkaAutomation.Trust.Gate

  @step_stop [:mishka_cms, :automation_memory, :step, :stop]

  @typedoc "How a memory run ended."
  @type outcome :: :ok | :failed | :timeout | :over_budget

  @doc """
  Walks `plan` from the entry of the start `ctx.start_key` with `input`. `ctx` holds `:key` (the
  run's key), `:site_id`, `:actor`, `:deadline` (a monotonic millisecond), `:max_delay_ms`,
  `:start_type`, `:depth`, the depth of the event that started it (0 when not given), `:touched`, the marks of its
  input (`MishkaAutomation.Guard.Words`), and `:answer`, what is called with the run's answer (nothing when not given).
  """
  @spec walk(Plan.t(), map(), map()) :: {outcome(), map()}
  def walk(%Plan{} = plan, input, ctx) do
    state = %{
      plan: plan,
      ctx: ctx,
      data:
        Words.given(
          %{
            "input" => input,
            "steps" => %{},
            "trigger" => %{"start" => ctx.start_key, "type" => ctx[:start_type]}
          },
          Words.begun(%{}, ctx[:touched] || [])
        ),
      read: [],
      spends_as: Ecto.UUID.generate(),
      visits: %{},
      edges: %{},
      steps_done: 0,
      max_steps: get_in(plan.limits, ["max_steps"]) || 1_000,
      last: nil
    }

    case Map.get(plan.entries, ctx.start_key) do
      nil -> {:failed, %{error: gettext("The workflow has no such start."), step: nil}}
      entry -> step(state, entry)
    end
  end

  defp step(state, id) do
    cond do
      System.monotonic_time(:millisecond) > state.ctx.deadline ->
        {:timeout, %{error: gettext("The run ran past its time limit."), step: id}}

      state.steps_done >= state.max_steps ->
        {:over_budget, %{error: gettext("The run took more steps than it may."), step: id}}

      true ->
        visit = Map.get(state.visits, id, 0) + 1
        state = %{state | visits: Map.put(state.visits, id, visit)}
        step = Map.fetch!(state.plan.steps, id)
        state = %{state | read: Words.read_by(step.step, state.data)}
        answer = held(step, state) || attempt(step, state, visit, 1, nil)
        events(state, step, answer)
        answered(answer, step, state, visit)
    end
  end

  # A step a person looks at first once it read words from outside: nobody can be asked here.
  defp held(_step, %{read: []}), do: nil

  defp held(step, %{ctx: %{site_id: site_id}} = state) do
    at = %{given: state.data, read: state.read, steps: steps(state), site_id: site_id}

    case step.step |> Floor.hold(Gate.of(step.step, site_id), site_id) |> Floor.held(at) do
      [] -> nil
      _marks -> {:final, Floor.refused(step.name)}
    end
  end

  defp steps(%{plan: %{steps: steps}}), do: for({_id, %{step: step}} <- steps, do: step)

  defp attempt(step, state, visit, try, resume) do
    data = Map.put(state.data, "round", visit)

    %{settings: step.settings, input: data, prepared: step.prepared}
    |> step.module.run(context(step, state, visit, resume))
    |> answer()
    |> again(step, state, visit, try)
  end

  defp context(step, state, visit, resume) do
    key = state.ctx.key

    origin =
      Origin.marked(
        %{workflow_id: state.plan.workflow_id, run_id: key, depth: state.ctx[:depth] || 0},
        state.read
      )

    %{
      run_id: key,
      step_id: step.id,
      visit: visit,
      key: "#{key}:#{step.id}:#{visit}",
      site_id: state.ctx.site_id,
      actor: Origin.acting(state.ctx.actor, origin),
      memory: true,
      origin: origin,
      deadline: state.ctx.deadline,
      started_by_kind: state.ctx[:started_by_kind],
      trigger_id: state.ctx[:trigger_id],
      group_budgets: step.step["group_budgets"],
      spends_as: state.spends_as,
      sample_every: state.plan.memory.sample_every,
      knowledge: state.plan.knowledge,
      script_ms: state.ctx[:script_ms],
      script_mb: state.ctx[:script_mb]
    }
    |> put_resume(resume)
  end

  defp put_resume(context, nil), do: context
  defp put_resume(context, resume), do: Map.put(context, :resume, resume)

  defp answer({:ok, %{effects: [_effect | _more]}}),
    do:
      {:final,
       gettext(
         "The step left an effect to deliver after the run, which a memory run cannot keep: run it durable."
       )}

  defp answer({:ok, %{outcome: outcome, output: output} = done}),
    do: {:done, outcome, output, Words.told(done)}

  defp answer({:ok, %{wait: %{until: %DateTime{} = until}}}), do: {:sleep, until}

  defp answer({:ok, %{wait: _wait}}),
    do: {:final, gettext("The step waits for a person, which a memory run cannot.")}

  defp answer({:ok, _other}), do: {:final, gettext("The step answered nothing the engine knows.")}

  defp answer({:error, reason}) do
    case Jido.Error.retryable?(reason) do
      true -> {:failed, Piece.message(reason)}
      false -> {:final, Piece.message(reason)}
    end
  end

  defp again({:sleep, until}, step, state, visit, try) do
    ms = DateTime.diff(until, DateTime.utc_now(), :millisecond)
    left = state.ctx.deadline - System.monotonic_time(:millisecond)

    case ms <= min(state.ctx.max_delay_ms, left) do
      true ->
        Memory.idle()
        Process.sleep(max(ms, 0))
        attempt(step, state, visit, try, %{"timeout" => false})

      false ->
        {:final,
         plain(
           "default",
           gettext_noop("A memory run waits at most {$ms} ms, and never past its own time."),
           ms: state.ctx.max_delay_ms
         )}
    end
  end

  defp again({:failed, _message}, %{tries: tries, unsafe: false} = step, state, visit, try)
       when try < tries,
       do: attempt(step, state, visit, try + 1, nil)

  defp again(answer, _step, _state, _visit, _try), do: answer

  defp answered({:done, outcome, output, told}, step, state, visit) do
    state
    |> told(step, output)
    |> put_step(step, outcome, output, visit, told)
    |> follow(step.id, outcome)
  end

  defp answered({_failed, message}, step, state, visit) do
    case Map.get(state.plan.edges, {step.id, "error"}) do
      nil ->
        {:failed, %{error: message, step: step.id}}

      _edge ->
        state
        |> put_step(step, "error", %{"error" => message}, visit)
        |> follow(step.id, "error")
    end
  end

  # Only the first Answer step is the run's answer.
  defp told(%{ctx: %{answer: tell} = ctx} = state, %{module: StepType.Answer}, %{
         "answer" => answer
       })
       when is_function(tell, 1) do
    tell.(answer)
    %{state | ctx: %{ctx | answer: nil}}
  end

  defp told(state, _step, _output), do: state

  defp put_step(state, step, outcome, output, visit, told \\ nil) do
    words = Words.of_answer(step.step, state.read, output, nil, told)
    answer = Words.kept_on(%{"outcome" => outcome, "output" => output}, words)

    answer =
      case step.keep_rounds do
        true ->
          kept = get_in(state.data, ["steps", step.id, "rounds"]) || []
          rounds = kept ++ [Map.put(answer, "round", visit)]
          answer |> Words.of_rounds(kept) |> Map.put("rounds", rounds)

        false ->
          answer
      end

    %{
      state
      | data: put_in(state.data, ["steps", step.id], answer),
        steps_done: state.steps_done + 1,
        last: output
    }
  end

  defp follow(state, from, outcome) do
    case Map.get(state.plan.edges, {from, outcome}) do
      nil -> {:ok, %{output: state.last, step: from, steps: state.steps_done}}
      edge -> take(state, from, edge)
    end
  end

  defp take(state, from, edge) do
    key = {from, edge.to, edge.on}
    taken = Map.get(state.edges, key, 0) + 1

    case is_integer(edge.max_visits) and taken > edge.max_visits do
      false ->
        step(%{state | edges: Map.put(state.edges, key, taken)}, edge.to)

      true when is_binary(edge.exhausted_to) ->
        step(state, edge.exhausted_to)

      true when edge.ends_at_cap ->
        {:ok, %{output: state.last, step: from, steps: state.steps_done}}

      true ->
        {:failed,
         %{
           error:
             plain("default", gettext_noop("The loop from {$from} to {$to} reached its limit."),
               from: from,
               to: edge.to
             ),
           step: from
         }}
    end
  end

  defp events(%{plan: %{memory: %{step_events: true}}} = state, step, answer) do
    :telemetry.execute(@step_stop, %{}, %{
      site_id: state.ctx.site_id,
      workflow_id: state.plan.workflow_id,
      step_id: step.id,
      outcome: elem(answer, 0)
    })
  end

  defp events(_state, _step, _answer), do: :ok
end
