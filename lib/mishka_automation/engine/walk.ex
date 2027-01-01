# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Walk do
  @moduledoc """
  The engine's one cursor walker (ADR 0004): it runs the current step as a piece
  (`MishkaAutomation.Engine.Piece`), follows the edge its outcome names, and goes on until its
  cursor ends, fails, or waits. A run's cursor (`MishkaAutomation.Engine.Advance`) and a branch's
  (`MishkaAutomation.Engine.Branches`) both walk with it; the cursor's owner, a module with the
  `MishkaAutomation.Engine.Walk` callbacks, says how progress is written, what a step reads, what
  a step the owner handles itself does, and what the end is.

  ## What it writes, and when

    * A `MishkaAutomation.StepRun` for each piece before it runs, settled after (`settle/3`). A run
      that ended while its step worked, stopped by a person or with its branch's group, takes
      nothing from it: the write is refused by the database, what the step brought back stays on its
      step run, and no step, try, wait, effect or outcome follows (`c:over/1`, ADR 0047).
    * The owner's progress when the cursor takes an edge, so a page follows it live and a job that
      is run again starts where this one stopped. Running a piece again returns its saved answer,
      so a repeat never runs a step twice.
    * A `MishkaAutomation.Wait` when the cursor must wait: for a timer, for a person, for the
      run a "Run another workflow" step started (`MishkaAutomation.Engine.Subflow`), for room in
      a budget (`MishkaAutomation.Resources.Fragments.WaitBudget`), for something outside the run
      (`MishkaAutomation.Engine.Outside`), or before the next attempt of a step that failed (with its
      backoff, doubled for each attempt). It carries the key of the piece that opened it, so a job
      that runs again finds it instead of opening a second one; the journal's lines of one moment carry keys too
      (`MishkaAutomation.Engine.Lines`).

  ## Rules on the way

    * A step that answers `continue` (a checkpoint) is called again with it, each call its own
      Durable execution; between calls the job may yield, and the next job goes on from the
      checkpoint its step run keeps. Its time limit counts all its calls; one call is held to
      `attempt_max_seconds`. Calls are not steps: they do not count toward `max_steps`. The plugins
      before the step are told of it once, before its first call, and what they set it to holds
      for each call (`MishkaAutomation.Engine.PluginSettings`).
    * Before each step the cursor's nearest time limit (`deadline/1`) is compared with the clock,
      with no query; past it, the owner says what happens (`timed_out/1`). One attempt ends by
      that limit, and a wait (a person, a timer, a retry's pause) ends by it too.
    * A wait with a time queues its own `:expire` job (`MishkaAutomation.Wait`) for that time, so
      the cursor wakes when its time comes, not at the next minute; the trigger's scheduler stays
      as the net under a lost job.
    * A step that waits for room in a budget stays at the same visit and attempt: a hold is no
      failed try. The time it waits does not count against its run's limit, only against its own
      group's; a step held again after it woke waits again, for as long as it takes.
    * One job never outlives Oban's Lifeline: before a step, a job that ran past
      `slice_seconds`, or that has no room left for one more attempt, writes where it is and
      queues its successor (`MishkaAutomation.Engine.Limits`). One attempt of a step is held to
      `attempt_max_seconds`.
    * A job runs the steps of its own lane (`MishkaAutomation.Engine.Lane`): before one of the other
      lane it writes where it is and queues its successor there.
    * A step's outcome follows the one edge with that `on`; with none, the cursor has ended. When
      the outcome did not go well, or steps after it did not run for it
      (`MishkaAutomation.StepType.unfollowed/3`), the cursor's data keeps it as `ended_on`.
      A person's step refused with no edge for it (`rejected`, or `timed_out`: nobody answered
      in time) stops the cursor instead (`stopped/2`, #30: "Reject and stop the run"; "an ended
      card is never approved").
    * Before a step acts, the level gate (`MishkaAutomation.Trust.Gate`) reads its kind and risk
      class against the run's `level_at_start`, or its group's level when that is lower (a step's
      `level`), or its workflow's level of now when that is lower: a lowered level holds for a run
      that is going from its next step on, a raised one does not change it. The workflow's level is
      read, one small select, only before a step that would run alone, or an agent's part, whose
      tools ask by the same level; never at level 1, in a sandbox run, or for a step that asks
      anyway. A step that woke with the answer to its own card or wait goes on. The step runs alone,
      runs because a person's approval on the way covers it, or waits on its own Decisions card (a
      `MishkaAutomation.Wait` of purpose `:level_gate`). Approved, the step runs and is not asked again for its next attempts; refused or
      timed out, it never runs and the owner stops the cursor (`stopped/2`). Its step run keeps
      what the gate did (`level_gate`). Nobody is asked about a step that cannot run whatever they
      answer (`MishkaAutomation.StepType`'s `cannot/2`: its tool is off, "Never" or gone): it fails
      with why, and no card opens. A sandbox run is never held: nothing in it reaches the world.
    * When the step's type can say what the step will do (`MishkaAutomation.StepType`'s `card/2`,
      #310), that card is the step's own: it says the values, keeps a mark of them (`handed`), and
      its one yes is for both, so the step asks no second time. The plugins before the step are asked
      after the yes; when they, or anything else, left the step to do something the card did not say,
      it does nothing and a new card says so (`MishkaAutomation.Engine.Step`), at each attempt. A no
      to such a card is an answer of the step: it takes the step's `rejected` pipe when it has one.
    * A step's Guard may ask a person to look at it whatever the level says (`review/1`, #155):
      `"before"` holds it on the same card before it runs; `"result"` settles it, then waits on a
      card ("Go on after ...?") before its outcome is followed, and a refusal stops the cursor
      with the step never run again; `"error"` waits on a card ("Try ... once more?") only when
      it failed after its tries: approved, it is tried once more as its next attempt, refused, its
      failure goes on as it would have (its `error` edge, or the cursor fails). What such a card
      waits on is kept under `reviewing` in the cursor's data. Its cards are a look's (`purpose: :review`, the card's `review`),
      apart from the level gate's. A step that asks a person itself never takes one, and a
      sandbox run is never held.
    * Before that, a step whose type the site's blocklist names (`MishkaAutomation.BlockRule`,
      `with_blocks/1`) never runs, at any level and whatever a person said, nor in a sandbox run
      whose author picked "Run it for real": its step run fails with `level_gate: :blocked` and the rule in `blocked_by`, and the owner stops
      the cursor with the rule's why.
    * Every step is handed its run's site and acts as the person who started the run
      (`with_actor/1`, read once per job; `MishkaAutomation.Engine.Step`).
    * A failed step is tried again up to its `retry.max_attempts`; then it follows its `error`
      edge, or the cursor fails with the step's error. A step that said another try would fail
      the same way (`MishkaAutomation.Engine.Piece`'s `{:final, message}`) is not tried again,
      nor is a step a repeat of which may do its effect twice (`MishkaAutomation.StepType.repeat/1`
      is `:unsafe`, such as an HTTP call whose receiver ignores its key).
    * A step reads `round` beside `input` and `steps`: how many times it has run in this run,
      1 the first time, so a step a loop runs again knows which round it is in.
    * An edge with `max_visits` is taken at most that many times; one more goes to its
      `exhausted_to`, ends the cursor when it says `ends_at_cap` (as a step with no edge onwards
      does), or else fails it.
    * A step that answers the outcome `"changes"` with `"back_to"` in its output (a person asked
      for changes) sends the cursor back to that step, when it has no `changes` edge of its own.
      A run is sent back at most `loops.default` times (`MishkaAutomation.Settings.Defaults`, 2 unless
      the config says otherwise); one more fails it with the cap's sentence. A new run begun at a
      step (`MishkaAutomation.Engine.Advance.resume_at/3`) is no round.

  Its writes are the engine's own: they carry AshOban's private context, which only those actions'
  policies accept (`AshOban.Checks.AshObanInteraction`).

  ## Telemetry

  `[:mishka_cms, :automation_piece, :sliced]` after each call of a checkpointing step, with
  `:run_id`, `:step_id` and `:branch_id`; measurements `:slice` and `:run_ms` (its time so far).

  `[:mishka_cms, :automation_walk, :yielded]` when a job stops before a step and queues its
  successor, with `:site_id`, `:run_id`, `:branch_id`, `:step_id` and the `:lane` its successor
  runs in; measurement `:steps_done`.

  `[:mishka_cms, :automation_loop, :exhausted]` when a loop's cap is used up and the cursor takes
  its `exhausted_to` (nil when its path ends there), with `:site_id`, `:run_id`, `:from`, `:to` and `:exhausted_to`.

  `[:mishka_cms, :automation_level_gate, :checked]` when the level gate decides about a step that
  acts, with `:site_id`, `:run_id`, `:step_id`, `:level` (the one it went by), `:kind`, `:risk_class` and `:way`
  (`:alone`, `:covered`, `:asked` when a person already let it, `:ask`, `:refused`, `:blocked`
  by the site's blocklist, or `:cannot` when it would ask for a step that cannot run at all).

  `[:mishka_cms, :automation_wait, :opened]` when a cursor starts to wait, with `:site_id`,
  `:run_id`, `:branch_id` (nil for a run's own wait), `:step_id`, `:kind` and `:purpose`;
  measurement `:wait_ms`, the time until it ends by itself (0 when it has no time).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]
  alias MishkaAutomation.Plugins

  require Ash.Query

  alias MishkaAutomation.Channels.Reply
  alias MishkaAutomation.Decisions.Card

  alias MishkaAutomation.Engine.{
    CoveredWrites,
    EndedOn,
    Hooks,
    Lane,
    Limits,
    Lines,
    Needs,
    Origin,
    Piece,
    PluginSettings,
    Restart,
    Sandbox,
    Step,
    StepChecks,
    Subflow,
    Trial
  }

  alias MishkaAutomation.Engine.Needs.Notice
  alias MishkaAutomation.Evals.Findings
  alias MishkaAutomation.Guard.{Floor, Reader, Visitor, Words}
  import MishkaAutomation.Engine.Helpers, only: [moved: 1, step_name: 1, step_name: 2]
  alias MishkaAutomation.{BlockRule, People, PlainWords, Shapes, StepType}
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.Tools.Use
  alias MishkaAutomation.Triggers.Waiting
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomation.Workflow.Draft
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @refused ["rejected", "timed_out"]

  @typedoc """
  A cursor on its way: its owner module, the run, the definition's steps (dumped, by id), its
  edges and limits, the owner's `data`, the current step, the steps done, and what the owner keeps
  beside them.
  """
  @type state :: map()

  @doc "Whether the cursor may run its current step: `:go`, or the end to answer instead."
  @callback check(state()) :: :go | {:stop, term()}

  @doc "A step of a type the owner runs itself (a fan-out, a join), or `:walk` for a piece."
  @callback own(type :: String.t(), state()) :: :walk | {:done, term()}

  @doc "What the current step reads: the run's input and the steps done so far, at least."
  @callback given(state()) :: map()

  @doc "The scope of the cursor's pieces and what their step runs and waits carry."
  @callback place(state()) :: %{scope: String.t(), branch_id: String.t() | nil}

  @doc "Writes where the cursor is; answers the state with the row as written."
  @callback progress!(state()) :: state()

  @doc "A step asked a person: the run shows it waits for one."
  @callback asked(state()) :: state()

  @doc "The nearest time limit over the cursor (its run's, its group's, the groups' above), or nil."
  @callback deadline(state()) :: DateTime.t() | nil

  @doc "The cursor's time limit passed before its next step; answers what its job ends with."
  @callback timed_out(state()) :: term()

  @doc "The job stops before its next step and queues its successor; answers what it ends with."
  @callback yielded(state()) :: term()

  @doc "The cursor waits; answers what the owner's job ends with."
  @callback waiting(state()) :: term()

  @doc "The cursor reached its end (`nil`), or failed with a sentence."
  @callback ended(state(), error :: String.t() | nil) :: term()

  @doc "A person refused the current step and nothing follows that answer: the cursor stops, why."
  @callback stopped(state(), reason :: String.t()) :: term()

  @doc """
  The cursor's run (or its branch) ended while its step worked, so what the step brought back was
  refused (`settle/3`): the job ends here and changes nothing.
  """
  @callback over(state()) :: term()

  @doc "Walks the cursor from its current step and answers what its owner ends with."
  @spec walk(state()) :: term()
  def walk(%{owner: owner, current: id} = state) do
    with :go <- held(state),
         :go <- owner.check(state),
         :go <- in_time(owner.deadline(state)),
         :walk <- owner.own(state.steps[id]["type"], state),
         :go <- fits(state) do
      visit = get_in(state.data, ["visits", id]) || 1
      attempt = get_in(state.data, ["attempts", id]) || 1

      state
      |> put_in_data(["visits", id], visit)
      |> put_in_data(["attempts", id], attempt)
      |> run_step(visit, attempt)
    else
      {:stop, answer} -> answer
      {:done, answer} -> answer
      :yield -> yield(state)
      :late -> state.owner.timed_out(state)
    end
  end

  defp in_time(nil), do: :go

  defp in_time(deadline) do
    case DateTime.compare(DateTime.utc_now(), deadline) do
      :lt -> :go
      _passed -> :late
    end
  end

  # what is left of the cursor's time, in milliseconds; an attempt and a wait end by then
  defp left(state) do
    case state.owner.deadline(state) do
      nil -> nil
      deadline -> max(DateTime.diff(deadline, DateTime.utc_now(), :millisecond), 1)
    end
  end

  # The cursor stands on a step its version does not hold (a row written by hand or by a script,
  # never by the engine): the cursor ends with a sentence instead of a KeyError in the job.
  defp held(%{current: id, steps: steps} = state)
       when is_binary(id) and not is_map_key(steps, id),
       do:
         {:done,
          state.owner.ended(
            state,
            plain(
              "default",
              gettext_noop("A step this run needs, \"{$step}\", is missing from its version."),
              step: id
            )
          )}

  defp held(_state), do: :go

  # A job yields before a step once it ran past its slice, when one more attempt would not
  # end before the job's timeout (`MishkaAutomation.Engine.Limits`), when the step is of the other
  # lane, or when its server stops.
  defp fits(state) do
    started = Map.get_lazy(state, :started_ms, fn -> System.monotonic_time(:millisecond) end)

    yield? =
      Limits.yield?(
        started,
        Map.get(state, :stepped, false),
        System.monotonic_time(:millisecond)
      )

    if yield? or other_lane?(state) or Restart.stopping?(state), do: :yield, else: :go
  end

  defp other_lane?(%{queue: queue, steps: steps, current: id}),
    do: Lane.of_queue(queue) not in [nil, Lane.of_step(steps[id])]

  defp yield(state) do
    :telemetry.execute(
      [:mishka_cms, :automation_walk, :yielded],
      %{steps_done: state.steps_done},
      %{
        site_id: state.run.site_id,
        run_id: state.run.id,
        branch_id: state.owner.place(state).branch_id,
        step_id: state.current,
        lane: Lane.of_step(state.steps[state.current])
      }
    )

    state.owner.yielded(state)
  end

  defp run_step(%{current: id, data: data} = state, visit, attempt) do
    {state, payload} = needed(state, id, resume(data["resume"], id, visit))
    {answer, resume} = gate_answer(payload)
    state = Map.update!(state, :data, &Floor.vouched(&1, answer || resume))

    case get_in(data, ["reviewing", id]) do
      %{"visit" => ^visit} = review -> reviewed(state, review, answer)
      _none -> run_step(state, visit, attempt, {answer, resume})
    end
  end

  defp run_step(%{current: id, owner: owner} = state, visit, attempt, {answer, resume}) do
    step = Map.fetch!(state.steps, id)
    place = owner.place(state)
    facts = Gate.of(step, state.run.site_id)
    state = state |> with_blocks() |> with_actor()

    given = state |> owner.given() |> at_visit(state.data, step["id"], visit)

    read = Words.read_by(step, given)
    vouched = Floor.vouched_at(state.data, if(place.branch_id, do: state.run.data))
    hold = Floor.hold(step, facts, state.run.site_id)

    held =
      Floor.held(hold, %{
        given: given,
        read: read,
        vouched: vouched,
        steps: Map.values(state.steps),
        site_id: state.run.site_id
      })

    state =
      Map.put(state, :read, %{
        held: held,
        hold: hold,
        step: step,
        given: given,
        vouched: vouched
      })

    {way, state} = way_now(state, step, facts, answer, {visit, resume})

    {way, reply} = replied(way, state, step, %{facts: facts, given: given})

    way =
      way
      |> unless_needs(state, step, answer || resume)
      |> unless_cannot(state, step, given)

    piece = %{
      run_id: state.run.id,
      scope: place.scope,
      site_id: state.run.site_id,
      actor_id: state.run.started_by_id,
      actor: state.run_actor,
      origin: state.run |> Origin.of_run() |> Origin.marked(read) |> Origin.vouched(vouched),
      touched: read,
      visitor: Visitor.asked?(state.run),
      held: held,
      step: step,
      visit: visit,
      attempt: attempt,
      data: given,
      resume: resume,
      sandbox: state.run.sandbox,
      trial: Trial.of(state.run),
      stand_in: state.run |> stand_in(step) |> Sandbox.held(hold, held),
      reply: reply,
      timeout_ms: state |> left() |> min_left(Limits.attempt_ms(step, state.limits))
    }

    recorded = Map.put(piece, :input, received(piece, state))

    recorded(state, recorded, place, {facts, gated(way)}, fn step_run ->
      step_at(step_run, piece, {step, place, facts, way}, {answer, resume}, state)
    end)
  end

  defp step_at(step_run, piece, {step, place, facts, way}, {answer, resume}, state) do
    told_answer(state, {step, place}, step_run, answer || resume)
    started(state.run, step, step_run, Map.put(piece, :went_on, went_on?(state, way)))

    piece =
      Map.merge(piece, %{
        slice: step_run.slices,
        checkpoint: step_run.checkpoint,
        step_run_id: step_run.id,
        started_by_kind: state.run.started_by_kind,
        level: if(not state.run.sandbox, do: level(state, step))
      })

    state = state |> Map.put(:place, place) |> Map.put(:stepped, true)
    gate_checked(state, step, facts, way)

    case way do
      :ask ->
        ask_person(step_run, piece, state, piece |> Piece.params() |> Step.card(state.run_actor))

      {:cannot, reason} ->
        answered({:final, reason}, step_run, piece, state)

      {:needs, missing} ->
        needing(step_run, piece, state, missing)

      {:refused, reason} ->
        refused_to_run(step_run, piece, state, reason, answer)

      {:blocked, rule} ->
        blocked_to_run(step_run, piece, state, rule)

      _go ->
        state = clear(state, way, step["id"], piece.visit, answer)
        let = let(state, step["id"], piece.visit)
        yes = CoveredWrites.mark(state, step, piece.visit)
        run_piece(step_run, step, Map.merge(piece, %{let: let, yes: yes}), state)
    end
  end

  # The step waited for something missing, and it is there.
  defp went_on?(_state, {:needs, _missing}), do: false
  defp went_on?(state, _way), do: state.needed != nil

  defp run_piece(step_run, step, piece, state) do
    case allowed(step_run, step, piece, state) do
      {:stop, message} ->
        answered({:failed, message}, step_run, piece, state)

      go ->
        piece = set_by_plugins(piece, go)
        plugins_said(go, state.run, step, step_run)
        started = System.monotonic_time(:millisecond)
        answer = Piece.run(piece)
        ran = System.monotonic_time(:millisecond) - started
        answered(answer, step_run, Map.put(piece, :ran_ms, ran), state)
    end
  end

  # The answer to a card the level gate opened comes back as `%{"level_gate" => answer}`
  # (`MishkaAutomation.Resources.Changes.EmitWaitEnded`): it is the gate's, never the step's.
  defp gate_answer(%{"level_gate" => answer}), do: {answer, nil}
  defp gate_answer(%{"review" => answer}), do: {answer, nil}
  defp gate_answer(resume), do: {nil, resume}

  # What the gate does with the step at the run's level, and again at the workflow's level of now when
  # the step would act (`with_level_now/1`). A step that goes on with the answer to its own card or
  # wait is not asked about again; only its tools go by the lower level.
  defp way_now(state, step, facts, answer, {visit, resume}) do
    state = Map.delete(state, :level_now)
    way = way(state, step, facts, answer, visit)

    case way == :alone or (way in [:asked, :covered] and facts.kind == :agent) do
      true ->
        now = with_level_now(state)

        case went_on_own?(resume) or level(now, step) == level(state, step) do
          true -> {way, now}
          false -> {way(now, step, facts, answer, visit), now}
        end

      false ->
        {way, state}
    end
  end

  defp went_on_own?(%{"budget" => _room}), do: false
  defp went_on_own?(resume), do: is_map(resume)

  @doc """
  The cursor's state with its workflow's level as it stands now under `:level_now`, which the gate
  goes by when it is lower than the run's. One small select; none for a sandbox run, which no level
  holds, and for one that began at level 1.
  """
  @spec with_level_now(state()) :: state()
  def with_level_now(%{run: %{sandbox: true}} = state), do: state
  def with_level_now(%{run: %{level_at_start: 1}} = state), do: state

  def with_level_now(%{run: %{workflow_id: id, site_id: site_id}} = state) do
    MishkaAutomation.Workflow
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:level])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> case do
      %{level: level} -> Map.put(state, :level_now, level)
      nil -> state
    end
  end

  @doc """
  Why `step` of a chunk may not run now, since its workflow's level was lowered while the run went and a
  person is asked about it now, or nil: no item of a chunk can wait for a card, so none of them runs.
  """
  @spec asks_now(state(), map()) :: String.t() | nil
  def asks_now(state, step) do
    with :alone <- level_gate(state, step),
         :ask <- state |> with_level_now() |> level_gate(step) do
      plain(
        "default",
        gettext_noop(
          "\"{$step}\" did not run: the level of its workflow was lowered meanwhile, so it waits for a person now. Start it again to be asked"
        ),
        step: step_name(step)
      )
    else
      _runs -> nil
    end
  end

  @doc """
  What the level gate does before `step` of the cursor (`MishkaAutomation.Trust.Gate.decide/4`)
  at the run's level, or the lower one of now that the state holds (`with_level_now/1`): nil when it
  has nothing to say (a sandbox run, a step that only steers),
  `:alone`, `:covered`, `:asked` (a person already let it run at this visit) or `:ask`, or
  `:blocked` when the site's blocklist refuses it (`with_blocks/1`). It reads nothing but what
  `MishkaAutomation.Trust.Gate.of/2` does. The chunk lane of a for-each asks it
  too, so a body with a step that would ask, or is blocked, runs one branch per item.
  """
  @spec level_gate(state(), map()) :: nil | :alone | :covered | :asked | :ask | :blocked
  def level_gate(state, step),
    do:
      state
      |> Map.delete(:read)
      |> with_blocks()
      |> way(step, Gate.of(step, state.run.site_id), nil, nil)
      |> gate_way()

  @doc """
  The cursor's state with its site's blocklist (`MishkaAutomation.BlockRule`) under `:blocks`, as
  it stands before this step (`MishkaAutomation.Hub.Rules.Kept.never/1`, no query once kept). When
  it cannot be read the job fails before the step and is tried again, so no step runs unasked.
  """
  @spec with_blocks(state()) :: state()
  def with_blocks(state) do
    case Kept.never(state.run.site_id) do
      {:ok, rules} -> Map.put(state, :blocks, rules)
      {:error, error} -> raise error
    end
  end

  @doc """
  The cursor's state with the person its run's steps act as under `:run_actor`: the one who
  started the run, with their permissions, or nil for a run nobody started. Read once for the job
  and kept as it goes on: the job's own actor when it is that person (no query), else one read
  (`MishkaAutomation.Engine.Actor.lookup/1`). A person who is gone is nil here, and their run's
  steps fail rather than act as nobody (`MishkaAutomation.Engine.Step`).
  """
  @spec with_actor(state()) :: state()
  def with_actor(%{run: %{started_by_id: nil}} = state), do: Map.put_new(state, :run_actor, nil)

  def with_actor(%{run: %{started_by_id: id}} = state),
    do: Map.put_new_lazy(state, :run_actor, fn -> run_actor(state.opts[:actor], id) end)

  defp run_actor(%{id: id} = actor, id), do: AccessPermissions.with_permissions(actor)

  defp run_actor(_job_actor, id) do
    case MishkaAutomation.Engine.Actor.lookup(%{"id" => id}) do
      {:ok, actor} -> actor
      {:error, _gone} -> nil
    end
  end

  # A sandbox run is held by no level; a step it runs for real is still never one the site blocks.
  defp way(%{run: %{sandbox: true} = run} = state, step, _facts, _answer, _visit) do
    case stand_in(run, step) do
      %{"mode" => mode} when mode in ["run", "read"] -> blocked(state, step, fn -> nil end)
      _written_down -> nil
    end
  end

  defp way(state, step, facts, answer, visit),
    do: blocked(state, step, fn -> unblocked(state, step, facts, answer, visit) end)

  defp blocked(state, step, otherwise) do
    case Enum.find(state.blocks, &BlockRule.blocks_step?(&1.pattern, step)) do
      nil -> otherwise.()
      rule -> {:blocked, rule}
    end
  end

  defp unblocked(_state, _step, _facts, %{"answer" => "approved"}, _visit), do: :asked

  defp unblocked(_state, step, _facts, %{"gone" => _server} = answer, _visit),
    do: {:cannot, not_let(step, answer)}

  defp unblocked(_state, step, _facts, %{} = answer, _visit),
    do: {:refused, not_let(step, answer)}

  defp unblocked(state, %{"id" => id} = step, facts, nil, visit) do
    case get_in(state.data, ["cleared", id]) do
      ^visit when is_integer(visit) -> :asked
      _not_yet -> step |> review() |> before(state, step, facts) |> at_least(state, visit)
    end
  end

  # A step waits for what it cannot run without (`MishkaAutomation.Engine.Needs`), whatever its level
  # would do. A step a rule refuses stays refused, one whose card ended with its server ends as the
  # card said, and a sandbox run waits for nothing.
  defp unless_needs(way, %{run: %{sandbox: true}}, _step, _answer), do: way
  defp unless_needs(way, _state, _step, %{"gone" => _server}), do: way

  defp unless_needs({refused, _why} = way, _state, _step, _answer)
       when refused in [:blocked, :refused, :cannot],
       do: way

  defp unless_needs(way, state, step, _answer) do
    case step |> Needs.of_step(state.run.workflow_id) |> Needs.missing(state.run.site_id) do
      missing when missing == %{} -> way
      missing -> {:needs, missing}
    end
  end

  # Nobody is asked to let a step run that cannot run at all.
  defp unless_cannot(:ask, state, step, given) do
    actor = Origin.acting(state.run_actor, %{run_id: state.run.id})

    case Step.cannot(step, %{site_id: state.run.site_id, actor: actor, data: given}) do
      nil -> :ask
      reason -> {:cannot, reason}
    end
  end

  defp unless_cannot(way, _state, _step, _given), do: way

  # "Before" asks a person whatever the level says; otherwise the level decides.
  defp before("before", _state, _step, _facts), do: :ask

  defp before(_review, state, step, facts) do
    started_by = Floor.started_by(state.run.started_by_kind, state[:read][:vouched] || [])
    level = state |> level(step) |> Gate.at(started_by, facts)
    Gate.decide(level, facts, covered?(state, step), fn -> sure?(state, step, facts, level) end)
  end

  # An answer to the chat message that started the run goes out by itself, waits with its own reason, or is
  # not said at all (`MishkaAutomation.Channels.Reply`). A yes a person gave on the way there stays theirs,
  # and a step that says "Before" asks.
  defp replied(way, state, step, at) when way in [:ask, :covered] do
    at = Map.merge(at, %{level: level(state, step), steps: state.steps})

    case {Reply.of_step(state.run, step, at), review(step), way} do
      {nil, _review, way} -> {way, nil}
      {{:never, why}, _review, _way} -> {:alone, %{"way" => "never", "why" => why}}
      {_way, _review, :covered} -> {:covered, nil}
      {{:ask, why}, nil, :ask} -> {:ask, %{"way" => "ask", "why" => why}}
      {:alone, nil, :ask} -> {:alone, %{"way" => "alone"}}
      {_way, _a_person_looks, :ask} -> {:ask, nil}
    end
  end

  defp replied(way, _state, _step, _at), do: {way, nil}

  # A step that read words from outside is held more strictly than its level says (`Floor`).
  defp at_least(way, %{read: %{held: held} = read} = state, visit),
    do: Floor.way(way, held, fn -> shown?(state, read, visit) end)

  defp at_least(way, _state, _visit), do: way

  # Whether a yes on the way was given to a card that showed the words themselves.
  defp shown?(state, %{step: %{"id" => id} = step, given: given}, visit) do
    paths = Words.marked(step, given)

    CoveredWrites.mark(state, step, visit) != nil or
      id
      |> Gate.approvals(state.steps, state.edges, done(state))
      |> Enum.any?(fn {human, later} -> Floor.shown?(state.steps[human], later, paths) end)
  end

  defp sure?(%{run: run}, step, facts, level),
    do:
      Gate.sure?(step, facts, %{
        level: level,
        site_id: run.site_id,
        run_id: run.id,
        workflow_id: run.workflow_id
      })

  @doc """
  "When a person looks at this step" (`review` on the step, as data, `MishkaAutomation.Workflow.Step`):
  `"before"`, `"result"` or `"error"`, or nil when the level alone decides, and for a step that
  asks a person itself, whose own card is the look.
  """
  @spec review(map()) :: String.t() | nil
  def review(%{"review" => review} = step) when review in ["before", "result", "error"] do
    case human?(step["type"]) do
      true -> nil
      false -> review
    end
  end

  def review(_step), do: nil

  # The level a step runs at, the lowest of: the run's, its workflow's of now once read
  # (`with_level_now/1`), and its group's (`Gate.level_of/2`).
  defp level(state, step) do
    own = state.run.level_at_start || 2
    own |> min(state[:level_now] || own) |> Gate.level_of(step)
  end

  defp covered?(state, %{"id" => id}),
    do: Gate.covered?(id, state.steps, state.edges, done(state))

  defp done(state),
    do: Map.merge(get_in(state.run.data || %{}, ["steps"]) || %{}, state.data["steps"] || %{})

  defp gated(:ask), do: :asked
  defp gated({:refused, _reason}), do: :asked
  defp gated({:blocked, _rule}), do: :blocked
  defp gated({:cannot, _reason}), do: nil
  defp gated({:needs, _missing}), do: nil
  defp gated(way), do: way

  # A step a person let run keeps that answer for the attempts of this visit, with the mark of what
  # its card showed.
  defp clear(state, :asked, id, visit, %{} = answer) do
    state
    |> put_in_data(["cleared", id], visit)
    |> put_in_data(["let", id], answer["handed"])
  end

  defp clear(state, _way, _id, _visit, _answer), do: state

  defp let(state, id, visit) do
    case get_in(state.data, ["cleared", id]) do
      ^visit -> get_in(state.data, ["let", id])
      _not_asked -> nil
    end
  end

  defp uncleared(state, id) do
    data =
      for name <- ["cleared", "let"], reduce: state.data do
        data -> Map.replace_lazy(data, name, &Map.delete(&1, id))
      end

    %{state | data: data}
  end

  defp gate_checked(_state, _step, _facts, nil), do: :ok

  defp gate_checked(state, step, facts, way) do
    :telemetry.execute([:mishka_cms, :automation_level_gate, :checked], %{}, %{
      site_id: state.run.site_id,
      run_id: state.run.id,
      step_id: step["id"],
      level: level(state, step),
      kind: Gate.kind(facts),
      risk_class: facts.risk_class,
      way: gate_way(way)
    })
  end

  defp gate_way({:refused, _reason}), do: :refused
  defp gate_way({:blocked, _rule}), do: :blocked
  defp gate_way({:cannot, _reason}), do: :cannot
  defp gate_way({:needs, _missing}), do: :needs
  defp gate_way(way), do: way

  # The level gate holds the step: a card for that step, under its own key, so the step's own
  # wait after it is a wait of its own. A step whose Guard says "Before" is held by its look
  # instead (`purpose: :review`), whatever the level says. `card` is what the step's type says of
  # what it will do, or nil: then the card names the step only.
  defp ask_person(step_run, piece, state, card) do
    {purpose, key, look} = held_by(review(piece.step))

    decision =
      %{
        title:
          plain("default", gettext_noop("Let \"{$step}\" run?"), step: step_name(piece.step)),
        prompt:
          piece[:reply]["why"] ||
            asked_why(review(piece.step), piece.step, state.run.started_by_kind),
        held_why: piece[:reply]["why"]
      }
      |> Map.merge(
        Map.take(card || %{}, [:title, :prompt, :body, :look, :handed, :outside, :calls])
      )
      |> Map.merge(piece.held |> Floor.card(state.read.hold) |> own_reason(piece[:reply]["why"]))
      |> Map.merge(look)
      |> once_more(state, piece.step)
      |> Map.merge(%{
        kind: "approval",
        level_gate: true,
        answered_by: answerers(card),
        may_send_back: false,
        expires_at: nil
      })

    asked = %{
      kind: :decision,
      purpose: purpose,
      until: nil,
      decision: decision,
      key: Piece.durable_id(piece) <> key
    }

    settled(state, piece, step_run, %{state: :waiting}, fn step_run ->
      parked(state, piece, step_run, asked)
    end)
  end

  # An answer in a chat that waits says its own reason.
  defp own_reason(card, nil), do: card
  defp own_reason(card, _why), do: Map.delete(card, :why)

  # A step its checks sent back is asked for again only when its try can change something
  # (`covers_next/3`): the card says which round it is and what they found.
  defp once_more(decision, state, %{"id" => id} = step) do
    case get_in(state.data, ["back", id]) do
      %{"found" => found, "round" => round} ->
        title =
          plain("default", gettext_noop("Let \"{$step}\" run again? Fix round {$round}"),
            step: step_name(step),
            round: round - 1
          )

        why = plain("default", gettext_noop("Its checks sent it back for this:"), [])
        body = [why | found] ++ List.wrap(decision[:body])
        Map.merge(decision, %{title: title, body: Enum.join(body, "\n")})

      _first_try ->
        decision
    end
  end

  defp answerers(%{answered_by: [_one | _more] = named}), do: named
  defp answerers(_nobody_named), do: ["role:publisher"]

  defp held_by("before"),
    do:
      {:review, ":review_before",
       %{
         review: "before",
         why: gettext("Its Guard asks a person before it runs, at every level.")
       }}

  defp held_by(_review), do: {:level_gate, ":level_gate", %{}}

  defp asked_why("before", step, _started_by),
    do:
      plain(
        "default",
        gettext_noop(
          "\"{$step}\" waits for a person before it runs, as its Guard says, at every level."
        ),
        step: step_name(step)
      )

  defp asked_why(_review, step, :chat),
    do:
      plain(
        "default",
        gettext_noop(
          "A chat message started this run, so \"{$step}\" waits for a person before it runs."
        ),
        step: step_name(step)
      )

  defp asked_why(_review, step, :bot),
    do:
      plain(
        "default",
        gettext_noop("At its level, \"{$step}\" waits for a person before it wakes."),
        step: step_name(step)
      )

  defp asked_why(_review, step, _started_by),
    do:
      plain(
        "default",
        gettext_noop("At this workflow's level, \"{$step}\" waits for a person before it runs."),
        step: step_name(step)
      )

  # A person did not let the step run: it never runs. A no to the step's own card takes the step's
  # `rejected` pipe when it has one, as the card said; otherwise the run stops with why.
  defp refused_to_run(step_run, %{step: %{"id" => id} = step} = piece, state, reason, answer) do
    case answer["handed"] && edge(state, id, "rejected") do
      nil ->
        attributes = %{state: :failed, error: reason, level_gate: :refused}

        settled(state, piece, step_run, attributes, fn step_run ->
          Lines.step_failed(state.run, step, step_run, reason)
          state.owner.stopped(state, reason)
        end)

      _pipe ->
        output = Map.take(answer, ["note", "by"])

        attributes = %{
          state: :succeeded,
          outcome: "rejected",
          output: output,
          level_gate: :refused
        }

        settled(state, piece, step_run, attributes, fn step_run ->
          woke = woke_by(Map.put(piece, :resume, answer), "rejected", state)
          Lines.step_done(state.run, step, step_run, "rejected", false, 0, woke, [])
          state |> put_step(id, "rejected", output) |> follow("rejected")
        end)
    end
  end

  # The site's blocklist refuses the step: it never runs, and the run stops with the rule's why. A
  # step let by a person keeps the step run its card was asked for, so what the gate did is written
  # again here, for the rule's count and drawer.
  defp blocked_to_run(step_run, piece, state, rule) do
    reason = blocked_reason(piece.step, rule)

    attributes = %{
      state: :failed,
      error: reason,
      level_gate: :blocked,
      blocked_by: rule.pattern
    }

    settled(state, piece, step_run, attributes, fn step_run ->
      Lines.step_failed(state.run, piece.step, step_run, reason)
      state.owner.stopped(state, reason)
    end)
  end

  @doc """
  Why the site's blocklist refuses `step` now (`reason`) and the `pattern` of its rule, or nil when
  it does not: a chunk of a for-each asks it before each of its steps, so a rule added after its
  lane was picked still holds.
  """
  @spec blocked_now(state(), map()) :: %{reason: String.t(), pattern: String.t()} | nil
  def blocked_now(state, step) do
    case state |> with_blocks() |> way(step, nil, %{"answer" => "approved"}, nil) do
      {:blocked, rule} -> %{reason: blocked_reason(step, rule), pattern: rule.pattern}
      _not_blocked -> nil
    end
  end

  defp blocked_reason(step, rule) do
    why = String.trim_trailing(rule.why, ".")
    tool = Use.tool_of(step)

    case BlockRule.blocks?(rule.pattern, tool) do
      true ->
        plain(
          "default",
          gettext_noop(
            ~s("{$step}" uses the tool "{$tool}", which is blocked on this site: {$why})
          ),
          step: step_name(step),
          tool: PlainWords.tool(tool),
          why: why
        )

      false ->
        plain("default", gettext_noop("\"{$step}\" is blocked on this site: {$why}"),
          step: step_name(step),
          why: why
        )
    end
  end

  # What the step cannot run without is missing: the run waits here (`purpose: :needs`), with the
  # answer the step was to begin with, a person's yes among them, kept in the cursor's data for when
  # it goes on (`needed/3`). Each wait of a visit has a key of its own. A step whose time to wait is
  # over fails with what is still missing.
  defp needing(step_run, %{step: %{"id" => id}} = piece, state, missing) do
    workflow = Needs.workflow(state.run)
    hours = Waiting.limits(workflow).hours

    case state.needed do
      "late" ->
        answered({:final, Needs.late_reason(missing, hours)}, step_run, piece, state)

      _first_or_again ->
        count = (get_in(state.data, ["needing", id, "count"]) || 0) + 1

        asked = %{
          kind: :timer,
          purpose: :needs,
          needs: Map.keys(missing),
          until: DateTime.add(DateTime.utc_now(), hours, :hour),
          run_left_ms: run_left(state.run),
          key: "#{Piece.durable_id(piece)}:needs_#{count}"
        }

        state =
          put_in_data(state, ["needing", id], %{"count" => count, "payload" => state.payload})

        settled(state, piece, step_run, %{state: :waiting}, fn step_run ->
          waited(state, piece, asked, &needed_told(&1, step_run, piece, state, workflow))
        end)
    end
  end

  defp needed_told(wait, step_run, piece, state, workflow) do
    missing = Needs.missing(wait.needs, state.run.site_id)
    Lines.waiting(state.run, piece.step, step_run, {:needs, Needs.short(missing)}, wait)

    case Needs.begin(workflow, missing) do
      true -> Notice.tell(workflow.id, workflow.site_id, wait.needs, :step)
      false -> if map_size(missing) < length(wait.needs), do: Needs.changed()
    end

    wait(state)
  end

  # What a step that waited for something missing begins with: the answer it had before it, not the
  # end of that wait, which only says whether its time is over (`:needed`).
  defp needed(state, id, %{"need" => how}) do
    payload = get_in(state.data, ["needing", id, "payload"])
    {Map.merge(state, %{payload: payload, needed: how}), payload}
  end

  defp needed(state, _id, payload),
    do: {Map.merge(state, %{payload: payload, needed: nil}), payload}

  defp not_let(step, %{"timeout" => true}),
    do:
      plain(
        "default",
        gettext_noop("Nobody let \"{$step}\" run in time, and an ended card is never approved"),
        step: step_name(step)
      )

  defp not_let(step, %{"gone" => server}),
    do:
      plain(
        "default",
        gettext_noop(
          ~s("{$step}" can't run any more: the server "{$server}" of its tool was removed)
        ),
        step: step_name(step),
        server: server
      )

  defp not_let(step, %{"note" => note}) when is_binary(note) and note != "",
    do:
      plain("default", gettext_noop("\"{$step}\" was not let run: {$note}"),
        step: step_name(step),
        note: String.trim_trailing(note, ".")
      )

  defp not_let(step, _answer),
    do: plain("default", gettext_noop("\"{$step}\" was not let run"), step: step_name(step))

  # The plugins before the step may change what it is set to, for every part of its work: `set` is
  # what the first part hands on with its checkpoint (`MishkaAutomation.Engine.PluginSettings`).
  defp set_by_plugins(piece, :go), do: piece

  defp set_by_plugins(piece, {:go, %{settings: settings}}),
    do: piece |> put_in([:step, "settings"], settings) |> Map.put(:set, settings)

  defp set_by_plugins(piece, {:kept, settings}), do: put_in(piece, [:step, "settings"], settings)

  # What they said is told before the step runs, one insert, and only when they said something.
  defp plugins_said({:go, %{log: [_one | _more] = lines}}, run, step, step_run) do
    lines =
      for {line, index} <- Enum.with_index(lines),
          do: Map.put_new(line, :key, "before:#{step_run.id}:#{index}")

    Lines.step_log(run, step, step_run, lines)
  end

  defp plugins_said(_go, _run, _step, _step_run), do: :ok

  # What a plugin around the step is handed of it: the run's data and the context, as `run/2` is.
  defp given(piece) do
    %{data: data, context: context} = Piece.params(piece)
    %{input: data, context: MishkaAutomation.Engine.Step.given(context, piece.actor)}
  end

  # After the step, its origin carries the marks of its answer: what a plugin keeps of it holds them too.
  defp held(piece, output) do
    marks =
      piece.step |> Words.of_answer(piece.touched, output, piece.resume, piece.told) |> Words.of()

    piece |> given() |> update_in([:context, :origin], &(&1 && Origin.marked(&1, marks)))
  end

  # A step past its own time limit fails; otherwise the plugins before it may stop it or set it
  # otherwise, once per piece and once more each time a person's answer wakes it. A later part goes
  # on unasked, with what they set before the first one.
  defp allowed(step_run, step, piece, state) do
    case over_time(step_run, step, state) do
      nil when is_nil(step_run.checkpoint) ->
        Hooks.before_run(state.run, step, step_run, given(piece))

      nil ->
        later_part(step_run, step, piece, state)

      message ->
        {:stop, message}
    end
  end

  defp later_part(%{plugin_settings: nil}, _step, _piece, _state), do: :go

  defp later_part(step_run, step, piece, state) do
    case PluginSettings.open(step_run) do
      %{} = settings -> {:kept, settings}
      nil -> Hooks.before_run(state.run, step, step_run, given(piece))
    end
  end

  # A step's own time limit counts every one of its checkpointed calls together.
  defp over_time(%{slices: 0}, _step, _state), do: nil

  defp over_time(step_run, step, state) do
    case Limits.step_ms(step, state.limits) do
      limit when is_integer(limit) and step_run.run_ms >= limit ->
        gettext("The step ran past its time limit.")

      _within ->
        nil
    end
  end

  @doc """
  `given`, what the steps of a cursor read, as step `id` reads it at `visit`: its round, and what sent it
  back, from the cursor's `data`.
  """
  @spec at_visit(map(), map(), String.t(), pos_integer()) :: map()
  def at_visit(given, data, id, visit),
    do: given |> Map.delete("back") |> Map.put("round", visit) |> with_back(data, id)

  # Who sent the step back for this round, when one did (`MishkaAutomation.Engine.Step.sent_back/2`).
  defp with_back(given, %{"back" => back}, id) when is_map_key(back, id),
    do: Map.put(given, "back", Map.take(back, [id]))

  defp with_back(given, _data, _id), do: given

  # What the attempt received, as its step run keeps it (no secret): its settings, the output of the
  # step before it in this job, the run's input, and the answer it woke with.
  defp received(piece, state) do
    %{
      "settings" => piece.step["settings"],
      "previous" => Map.get(state, :last),
      "input" => state.run.input,
      "resume" => piece.resume && Map.drop(piece.resume, ["handed", "lets"])
    }
    |> Map.reject(fn {_name, value} -> is_nil(value) end)
    |> Lines.received()
  end

  # The card this job woke from, when its step's "done" line will not say how it was answered: the
  # level's gate, a look before the step, an agent's tools. Read once a wake, with who answered it.
  defp told_answer(%{stepped: true}, _at, _step_run, _answer), do: :ok

  defp told_answer(state, {step, place}, step_run, %{} = answer)
       when is_map_key(answer, "answer") or is_map_key(answer, "timeout") or
              is_map_key(answer, "gone") do
    with false <- person_step?(step),
         %{} = wait <- card_of(state, step, place, step_run) do
      Lines.card_answered(state.run, step, step_run, wait, name_of(wait.answered_by_id))
    else
      _own_or_gone -> :ok
    end
  end

  defp told_answer(_state, _at, _step_run, _answer), do: :ok

  defp person_step?(%{"type" => type}) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> module.info().kind == :human
      :error -> false
    end
  end

  defp card_of(state, step, place, step_run) do
    MishkaAutomation.Wait
    |> Ash.Query.for_read(:engine_read, %{}, state.opts)
    |> Ash.Query.filter(
      run_id == ^state.run.id and step_id == ^step["id"] and visit == ^step_run.visit and
        kind == :decision and state in [:answered, :expired, :cancelled]
    )
    |> of_branch(place.branch_id)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!()
  end

  defp of_branch(query, nil), do: Ash.Query.filter(query, is_nil(branch_id))
  defp of_branch(query, id), do: Ash.Query.filter(query, branch_id == ^id)

  # A piece's first call says it started, and one a budget or something missing held that it goes on; any other call
  # after a wait or a checkpoint goes on quietly.
  defp started(run, step, step_run, %{went_on: true}), do: Lines.went_on(run, step, step_run)

  defp started(run, step, %{slices: 0} = step_run, %{resume: nil}),
    do: Lines.step_started(run, step, step_run)

  defp started(run, step, %{slices: 0} = step_run, %{resume: %{"budget" => _room}}),
    do: Lines.went_on(run, step, step_run)

  defp started(_run, _step, _step_run, _piece), do: :ok

  defp min_left(nil, ms), do: ms
  defp min_left(left, ms), do: min(left, ms)

  defp resume(%{"step_id" => id, "visit" => visit, "payload" => payload}, id, visit), do: payload
  defp resume(_resume, _id, _visit), do: nil

  # The step's log lines are written with its "done" line (one insert), or alone when a plugin
  # stopped it after it ran.
  defp answered({:done, %{outcome: outcome, output: output} = done}, step_run, piece, state) do
    output = Shapes.to_data(output)

    piece =
      Map.merge(piece, %{
        log: Map.get(done, :log, []),
        effects: Map.get(done, :effects, []),
        receipt_id: Map.get(done, :receipt_id),
        told: Words.told(done)
      })

    case Hooks.after_run(state.run, piece.step, step_run, outcome, output, held(piece, output)) do
      :ok ->
        done(Map.get(done, :recorded, false), outcome, output, step_run, piece, state)

      {:ok, %{output: changed, log: said, effects: asked}} ->
        piece = %{piece | log: piece.log ++ said, effects: piece.effects ++ asked}
        done(Map.get(done, :recorded, false), outcome, changed, step_run, piece, state)

      {:stop, message} ->
        Lines.step_log(state.run, piece.step, step_run, piece.log)
        answered({:failed, message}, step_run, piece, state)
    end
  end

  # What the step did before it asked to wait or to go on is told first, at its own time.
  defp answered({kind, %{log_lines: lines} = asked}, step_run, piece, state)
       when kind in [:wait, :continue] do
    Lines.step_log(state.run, piece.step, step_run, lines)
    answered({kind, Map.delete(asked, :log_lines)}, step_run, piece, state)
  end

  # A person let the step run on what its card showed, and it would now do something else: it did
  # nothing. A new card says what it would do. The step run moves to its next slice, so the piece the
  # next yes runs is a Durable execution of its own, and the card has a key of its own.
  defp answered({:wait, %{asks_again: card}}, step_run, piece, state) do
    sliced(state, piece, step_run, {step_run.checkpoint, 0}, fn moved ->
      ask_person(
        moved,
        Map.put(piece, :slice, moved.slices),
        uncleared(state, piece.step["id"]),
        card
      )
    end)
  end

  defp answered({:continue, checkpoint}, step_run, piece, state) do
    sliced(state, piece, step_run, {Shapes.to_data(checkpoint), piece.ran_ms}, fn sliced ->
      :telemetry.execute(
        [:mishka_cms, :automation_piece, :sliced],
        %{slice: sliced.slices, run_ms: sliced.run_ms},
        %{run_id: state.run.id, step_id: piece.step["id"], branch_id: state.place.branch_id}
      )

      walk(state)
    end)
  end

  # A piece that woke from a wait and waits again (an agent's second card, a call held once more)
  # moves its step run to the next slice first: the answer it wakes with comes back to the same
  # step run, and the piece it runs then must be a Durable execution of its own, not the one that
  # waited. Its wait may hand on a `checkpoint` to go on from.
  defp answered({:wait, asked}, %{slices: slices} = step_run, %{resume: resume} = piece, state)
       when is_map(resume) and not is_map_key(piece, :moved) do
    sliced(state, piece, step_run, {checkpoint(asked, step_run), 0}, fn moved ->
      answered({:wait, asked}, moved, Map.merge(piece, %{moved: slices + 1}), state)
    end)
  end

  defp answered({:wait, %{until: until}}, step_run, piece, state) do
    settled(state, piece, step_run, %{state: :waiting}, fn step_run ->
      waited(state, piece, %{kind: :timer, until: until}, fn wait ->
        Lines.waiting(state.run, piece.step, step_run, :timer, wait)
        wait(state)
      end)
    end)
  end

  # A model call no budget has room for (`MishkaAutomation.Resources.Fragments.WaitBudget`).
  defp answered({:wait, %{budget: hold}}, step_run, piece, state) do
    asked = %{
      kind: :timer,
      purpose: :budget,
      until: nil,
      held_by_id: hold.id,
      held_amount: hold.amount,
      run_left_ms: run_left(state.run)
    }

    settled(state, piece, step_run, %{state: :waiting}, fn step_run ->
      waited(state, piece, asked, fn _wait ->
        Lines.waiting(state.run, piece.step, step_run, :budget, hold.said)
        wait(state)
      end)
    end)
  end

  # The step itself found what it needs missing, a moment after the engine asked: it did nothing, and
  # moves to its next slice, so what it runs when it goes on is a Durable execution of its own.
  defp answered({:wait, %{needs: _needs}}, step_run, piece, state) do
    sliced(state, piece, step_run, {step_run.checkpoint, 0}, fn _moved -> walk(state) end)
  end

  # Something outside the run answers this step (`MishkaAutomation.Engine.Outside`).
  defp answered({:wait, %{outside: %{until: %DateTime{}} = outside}}, step_run, piece, state) do
    asked = %{
      kind: :timer,
      purpose: :outside,
      until: outside.until,
      outside_key: outside.key,
      outside_for: outside.for,
      outside_type: piece.step["type"],
      run_left_ms: run_left(state.run)
    }

    settled(state, piece, step_run, %{state: :waiting}, fn step_run ->
      waited(state, piece, asked, fn wait ->
        Lines.waiting(state.run, piece.step, step_run, {:outside, outside.for}, wait)
        wait(state)
      end)
    end)
  end

  defp answered({:wait, %{outside: _no_end}}, step_run, piece, state) do
    why = plain("default", gettext_noop("The step asked to wait for something with no end."), [])
    answered({:final, why}, step_run, piece, state)
  end

  # A "Run another workflow" step: the engine starts the run it asks for and the wait that names it,
  # in one transaction (`MishkaAutomation.Engine.Subflow`); a job that runs again finds the wait by
  # the piece's key and starts no second run. A run that could not start fails the step at once.
  defp answered({:wait, %{subflow: asked}}, step_run, piece, state) do
    key = Piece.durable_id(piece)
    open = &open_new(state, piece, Map.put(&1, :key, key))

    case with(nil <- opened(state, key), do: Subflow.start(state, asked, open)) do
      {:error, message} ->
        answered({:final, message}, step_run, piece, state)

      :over ->
        over(state, piece, step_run, %{})

      wait ->
        settled(state, piece, step_run, %{state: :waiting}, fn step_run ->
          Lines.waiting(state.run, piece.step, step_run, :subflow, wait)
          wait(state)
        end)
    end
  end

  # The card reads the steps done from the run's row (`MishkaAutomation.Decisions.Card`), so where
  # the cursor is gets written first, even between steps that are harmless to repeat.
  defp answered({:wait, %{decision: decision}}, step_run, piece, state) do
    asked = %{
      kind: :decision,
      until: decision.expires_at,
      decision: decision |> CoveredWrites.put(state, piece) |> Shapes.to_data()
    }

    settled(state, piece, step_run, %{state: :waiting}, fn step_run ->
      state |> progress(true) |> parked(piece, step_run, asked)
    end)
  end

  # The tool failed, and the CMS kept a receipt of it, or the step's call was stopped.
  defp answered({kind, %{message: message} = failed}, step_run, piece, state)
       when kind in [:failed, :final] do
    piece = failed |> Map.take([:receipt_id, :call_stopped_by]) |> Enum.into(piece)
    answered({kind, message}, step_run, piece, state)
  end

  defp answered({kind, message}, step_run, piece, state)
       when kind in [:failed, :final, :uncertain] do
    attributes = %{
      state: :failed,
      error: message,
      final: kind == :final,
      call_stopped_by: Map.get(piece, :call_stopped_by),
      receipt_id: Map.get(piece, :receipt_id)
    }

    settled(state, piece, step_run, attributes, fn step_run ->
      :ok = Hooks.on_error(state.run, piece.step, step_run, message)
      retry = piece.step["retry"]

      again(
        kind != :final and piece.attempt < retry["max_attempts"] and
          StepType.repeat(piece.step, state.run.site_id) != :unsafe,
        retry,
        message,
        piece,
        Map.put(state, :failed, step_run)
      )
    end)
  end

  # A card of the step is opened and the cursor waits for its answer.
  defp parked(state, piece, step_run, asked) do
    waited(state, piece, asked, fn wait ->
      Lines.waiting(state.run, piece.step, step_run, :decision, wait)
      state |> state.owner.asked() |> wait()
    end)
  end

  defp sliced(state, piece, step_run, {checkpoint, ran_ms}, then) do
    moved = put_set(%{checkpoint: checkpoint, ran_ms: ran_ms}, piece)

    step_run
    |> Ash.Changeset.for_update(:slice, moved, state.opts)
    |> Ash.update()
    |> moved()
    |> case do
      {:ok, moved} -> then.(moved)
      :stale -> over(state, piece, step_run, %{})
    end
  end

  defp put_set(%{checkpoint: %{}} = moved, %{set: settings}),
    do: Map.put(moved, :plugin_settings, PluginSettings.seal(settings))

  defp put_set(moved, _piece), do: moved

  defp checkpoint(%{checkpoint: checkpoint}, _step_run), do: Shapes.to_data(checkpoint)
  defp checkpoint(_asked, step_run), do: step_run.checkpoint

  defp run_left(%{deadline_at: nil}), do: nil

  defp run_left(%{deadline_at: deadline}),
    do: max(DateTime.diff(deadline, DateTime.utc_now(), :millisecond), 0)

  defp done(recorded?, outcome, output, step_run, piece, state) do
    words =
      Words.of_answer(piece.step, piece.touched, output, piece.resume, Map.get(piece, :told))

    attributes = %{
      state: :succeeded,
      outcome: outcome,
      output: output,
      touched: Words.of(words),
      recorded: recorded?,
      effects: piece.effects,
      receipt_id: Map.get(piece, :receipt_id)
    }

    settled(state, piece, step_run, attributes, fn step_run ->
      done = %{
        outcome: outcome,
        output: output,
        recorded: recorded?,
        receipt_id: Map.get(piece, :receipt_id)
      }

      woke = woke_by(piece, outcome, state)

      {next, state, checked} =
        state
        |> put_step(piece.step["id"], outcome, output, words)
        |> CoveredWrites.keep(piece, outcome)
        |> StepChecks.look(piece, step_run, done)

      Lines.step_done(
        state.run,
        piece.step,
        step_run,
        outcome,
        recorded?,
        Map.get(piece, :ran_ms),
        kept_by_checks(next) || woke,
        piece.log ++ checked
      )

      after_checks(next, state, piece, step_run, done)
    end)
  end

  # What the step's "done" line says in place of "done" when its checks kept it.
  defp kept_by_checks({:again, %{"round" => round}}), do: {:held, round - 1}
  defp kept_by_checks({:ask, _card}), do: {:held, nil}
  defp kept_by_checks(:wait), do: {:held, nil}
  defp kept_by_checks(:go), do: nil

  # The step's checks said what comes next (`MishkaAutomation.Engine.StepChecks`): it goes on, does
  # its work again with what they found, or a person decides, who then saw its result too.
  defp after_checks(:go, state, piece, step_run, %{outcome: outcome, output: output}) do
    case looks(state, piece.step) do
      "result" ->
        look_at(state, piece, step_run, %{"on" => "result", "outcome" => outcome})

      _none ->
        case unsure?(state, piece, outcome) do
          true -> look_at(state, piece, step_run, %{"on" => "unsure", "outcome" => outcome})
          false -> go_on(state, outcome, output)
        end
    end
  end

  defp after_checks({:again, back}, state, %{step: %{"id" => id} = step} = piece, _run, _done) do
    asked? = get_in(state.data, ["cleared", id]) == piece.visit
    state |> covers_next(step, asked?) |> move(id, back)
  end

  # Somebody is asked about the same already: the run waits at its step for the answer.
  defp after_checks(:wait, state, piece, _step_run, _done), do: move(state, piece.step["id"])

  defp after_checks({:ask, asked}, state, piece, step_run, %{outcome: outcome}) do
    review = %{
      "on" => "checks",
      "outcome" => outcome,
      "found" => asked.found,
      "round" => asked.round,
      "by_hand" => asked.by_hand
    }

    look_at(state, piece, step_run, review, asked.card)
  end

  # A reader of words from outside that could not tell, with no pipe for it: a person looks at them.
  defp unsure?(%{run: %{sandbox: true}}, _piece, _outcome), do: false
  defp unsure?(_state, %{touched: []}, _outcome), do: false

  defp unsure?(state, %{step: %{"id" => id} = step}, outcome),
    do: Reader.unsure?(step, outcome) and is_nil(edge(state, id, outcome))

  # A person's yes covers the next try of a step that only asks its model again: the same step and
  # the same input, with only what was found added. Any other step asks for that try, too.
  defp covers_next(state, %{"id" => id} = step, asked?) do
    case asked? and StepChecks.only_asks?(step, state.run.site_id) do
      true -> put_in_data(state, ["cleared", id], (get_in(state.data, ["visits", id]) || 0) + 1)
      false -> state
    end
  end

  # "After" and "If it fails": the step is settled, and a person looks at it before the run goes
  # on. The card is a look's (`purpose: :review`, `review` on the card), under a key of its own; what
  # it waits on is kept in the cursor's data under `reviewing`, so the answer goes on from there
  # without running the step again (`reviewed/3`). Both are written in one transaction: a cursor that
  # says it waits for a look finds its card, whenever its server was lost.
  defp look_at(state, piece, step_run, review, card \\ nil) do
    id = piece.step["id"]
    on = review["on"]

    asked = %{
      kind: :decision,
      purpose: :review,
      until: nil,
      decision: card || looked_at(on, piece.step, review),
      key: Piece.durable_id(piece) <> ":review_" <> on,
      held_workflow_id: if(on == "checks", do: state.run.workflow_id)
    }

    state = put_in_data(state, ["reviewing", id], Map.put(review, "visit", piece.visit))

    [MishkaAutomation.Run, MishkaAutomation.Branch, MishkaAutomation.Wait]
    |> Ash.transact(fn -> state |> progress(true) |> parked(piece, step_run, asked) end)
    |> moved()
    |> case do
      {:ok, parked} -> parked
      :stale -> state.owner.over(state)
    end
  end

  # A sandbox run is never held by a person's look, as the level gate never holds it.
  defp looks(%{run: %{sandbox: true}}, _step), do: nil
  defp looks(_state, step), do: review(step)

  defp looked_at("result", step, look) do
    %{
      kind: "approval",
      review: "result",
      outcome: look["outcome"],
      title: plain("default", gettext_noop("Go on after \"{$step}\"?"), step: step_name(step)),
      prompt:
        plain(
          "default",
          gettext_noop("\"{$step}\" ran. Look at its result before the run goes on."),
          step: step_name(step)
        ),
      why: gettext("Its Guard asks a person to look at its result, at every level."),
      answered_by: ["role:publisher"],
      may_send_back: false,
      expires_at: nil
    }
  end

  defp looked_at("unsure", step, look) do
    %{
      kind: "approval",
      review: "result",
      outcome: look["outcome"],
      title:
        plain("default", gettext_noop("Read what \"{$step}\" could not sort"),
          step: step_name(step)
        ),
      prompt:
        plain(
          "default",
          gettext_noop(
            "\"{$step}\" read words from outside the site and could not tell what they are. Read them yourself. Approve and the run ends here as it is; reject and it stops."
          ),
          step: step_name(step)
        ),
      why: gettext("Nothing follows such an answer in this workflow, so a person looks at it."),
      answered_by: ["role:publisher"],
      may_send_back: false,
      expires_at: nil
    }
  end

  defp looked_at("error", step, %{"message" => message}) do
    %{
      kind: "approval",
      review: "error",
      title: plain("default", gettext_noop("Try \"{$step}\" once more?"), step: step_name(step)),
      prompt:
        plain("default", gettext_noop("\"{$step}\" failed after its tries: {$message}"),
          step: step_name(step),
          message: String.trim_trailing(message, ".")
        ),
      why:
        gettext(
          "Its Guard asks a person when it fails after its tries, at every level. Approve to try it once more."
        ),
      answered_by: ["role:publisher"],
      may_send_back: false,
      expires_at: nil
    }
  end

  # The answer to a look at a step after it ran (`look_at/3`), never running it again: a result let
  # through goes on by its outcome, one refused stops the run; a failure let through tries the step
  # once more, one refused goes on as the failure would have.
  defp reviewed(state, _review, nil), do: wait(state)

  defp reviewed(%{current: id} = state, review, answer) do
    state =
      state
      |> Map.update!(
        :data,
        &(&1
          |> Map.delete("resume")
          |> Map.update("reviewing", %{}, fn r -> Map.delete(r, id) end))
      )

    step = state.steps[id]

    :ok = found_over(state, review, answer)

    case {review["on"], answer} do
      {"checks", %{"answer" => "changes"}} ->
        tried_again(state, step, review, answer)

      {on, %{"answer" => "approved"}} when on in ["result", "checks", "unsure"] ->
        go_on(state, review["outcome"], get_in(state.data, ["steps", id, "output"]))

      {on, answer} when on in ["result", "checks", "unsure"] ->
        state.owner.stopped(state, not_let_on(step, answer))

      {"error", %{"answer" => "approved"}} ->
        state |> put_in_data(["attempts", id], review["attempt"] + 1) |> walk()

      {"error", _answer} ->
        failed_on(state, step, review["message"], Words.from(review["touched"]))
    end
  end

  # "Try again" on the card of a step's checks: one more round with the person's words, counted with
  # every other time the run was sent back. After it a person is asked again.
  defp tried_again(%{current: id} = state, step, review, answer) do
    case sent_back(state.run, state.data) do
      {:ok, sent} ->
        Lines.run_resumed(state.run, step, sent, answer["note"])

        state
        |> Map.update!(:data, &Map.put(&1, "sent_back", sent))
        |> put_in_data(["fixing", id], review["round"] + 1)
        |> put_in_data(["by_hand", id], (review["by_hand"] || 0) + 1)
        |> covers_next(step, true)
        |> move(id, StepChecks.back(step, review, answer["note"]))

      {:error, message} ->
        fail(state, message)
    end
  end

  # What the step's checks found stays open while it is tried again, and is over with any other
  # answer to their card.
  defp found_over(_state, %{"on" => "checks"}, %{"answer" => "changes"}), do: :ok

  defp found_over(%{current: id} = state, %{"on" => "checks"}, %{"answer" => "approved"}),
    do: checks_answered(state, id, :let_through)

  defp found_over(%{current: id} = state, %{"on" => "checks"}, _answer),
    do: checks_answered(state, id, :stopped)

  defp found_over(_state, _review, _answer), do: :ok

  defp checks_answered(state, id, how) do
    :ok = Findings.answered(state, id, how)
    StepChecks.answered(state, state.steps[id], how)
  end

  defp not_let_on(step, %{"note" => note}) when is_binary(note) and note != "",
    do:
      plain("default", gettext_noop("The result of \"{$step}\" was not let through: {$note}"),
        step: step_name(step),
        note: String.trim_trailing(note, ".")
      )

  defp not_let_on(step, %{"timeout" => true}),
    do:
      plain(
        "default",
        gettext_noop(
          "Nobody looked at the result of \"{$step}\" in time, and an ended card is never approved"
        ),
        step: step_name(step)
      )

  defp not_let_on(step, _answer),
    do:
      plain("default", gettext_noop("The result of \"{$step}\" was not let through"),
        step: step_name(step)
      )

  # How a person's step woke, as its journal line says it: a card nobody answered in time says
  # what followed (its wait's card, read once, only then); an answer says the step's outcome, and who
  # gave it when the card was the step's own: any other card has a line of its own (`told_answer/4`).
  defp woke_by(%{resume: %{"timeout" => true}} = piece, _outcome, state) do
    case own_card(state, piece) do
      %{decision: decision} when is_map(decision) -> {:expired, Card.expired_text(decision)}
      _none -> {:expired, nil}
    end
  end

  defp woke_by(%{resume: %{"answer" => _answer}, step: step} = piece, outcome, state) do
    with true <- person_step?(step),
         %{answered_by_id: "" <> id} <- own_card(state, piece) do
      {:answered, outcome, {id, name_of(id)}}
    else
      _another_card -> {:answered, outcome}
    end
  end

  defp woke_by(_piece, _outcome, _state), do: nil

  defp own_card(state, piece), do: opened(state, Piece.durable_id(Map.put(piece, :resume, nil)))

  defp name_of(id) do
    case People.by_id([id], nil) do
      %{^id => %{name: name}} -> name
      _nobody -> nil
    end
  end

  defp go_on(%{current: id} = state, "changes", %{"back_to" => to} = answer)
       when is_binary(to) and is_map_key(state.steps, to) do
    case edge(state, id, "changes") do
      nil -> send_back(state, to, answer["note"])
      _edge -> follow(state, "changes")
    end
  end

  defp go_on(state, outcome, _output), do: follow(state, outcome)

  @doc """
  Sends the cursor back to step `to`, one more round of the run's sent-back count, or fails it
  when the count reached `loops.default` (`MishkaAutomation.Settings.Defaults`). `note` is what the
  person said about it, for the journal.
  """
  @spec send_back(state(), String.t(), String.t() | nil) :: term()
  def send_back(state, to, note \\ nil) do
    case sent_back(state.run, state.data) do
      {:ok, round} ->
        Lines.run_resumed(state.run, state.steps[to], round, note)

        state
        |> Map.update!(:data, &Map.put(&1, "sent_back", round))
        |> move(to, state.current)

      {:error, message} ->
        fail(state, message)
    end
  end

  @doc """
  The round a run sent back once more would be (`{:ok, round}`), or the cap's sentence when it was
  sent back `loops.default` times already.
  """
  @spec sent_back(map(), map()) :: {:ok, pos_integer()} | {:error, String.t()}
  def sent_back(run, data) do
    cap = MishkaAutomation.Settings.Defaults.get(run.site_id).loops.default
    round = (data["sent_back"] || 0) + 1

    case round > cap do
      false ->
        {:ok, round}

      true ->
        :telemetry.execute([:mishka_cms, :automation_loop, :exhausted], %{}, %{
          site_id: run.site_id,
          run_id: run.id,
          from: nil,
          to: nil,
          exhausted_to: nil
        })

        {:error,
         plain("default", gettext_noop("The run was sent back {$cap} times, its limit."),
           cap: cap
         )}
    end
  end

  defp again(true, retry, message, piece, state) do
    delay = retry["backoff_seconds"] * Integer.pow(2, piece.attempt - 1)
    until = DateTime.add(DateTime.utc_now(), delay, :second)

    waited(state, piece, %{kind: :timer, until: until, purpose: :retry}, fn _wait ->
      Lines.step_retried(state.run, piece.step, state.failed, message, delay)
      state |> put_in_data(["attempts", piece.step["id"]], piece.attempt + 1) |> wait()
    end)
  end

  defp again(false, _retry, message, piece, state) do
    Lines.step_failed(state.run, piece.step, state.failed, message)

    case looks(state, piece.step) do
      "error" ->
        look_at(state, piece, state.failed, %{
          "on" => "error",
          "message" => message,
          "attempt" => piece.attempt,
          "touched" => piece.touched
        })

      _none ->
        failed_on(state, piece.step, message, piece.touched)
    end
  end

  # A step failed for good: its "error" edge, or the cursor fails with its message.
  defp failed_on(state, %{"id" => id} = step, message, read) do
    case edge(state, id, "error") do
      nil ->
        fail(
          state,
          plain("default", gettext_noop("{$step} failed: {$error}"),
            step: step_name(step),
            error: message
          )
        )

      _edge ->
        failed = %{"error" => message}

        state
        |> put_step(id, "error", failed, Words.of_answer(step, read, failed))
        |> follow("error")
    end
  end

  @doc "Follows the edge of the current step named `outcome`, or ends the cursor when it has none."
  @spec follow(state(), String.t()) :: term()
  def follow(%{current: id} = state, outcome) do
    case edge(state, id, outcome) do
      nil -> no_edge(state, outcome)
      edge -> take(edge, state)
    end
  end

  defp no_edge(%{current: id} = state, outcome) when outcome in @refused do
    step = state.steps[id]

    case human?(step["type"]) do
      true -> state.owner.stopped(state, refused(step, outcome, Map.get(state, :last)))
      false -> ended_on(state, outcome)
    end
  end

  defp no_edge(state, outcome), do: ended_on(state, outcome)

  # An outcome that did not go well, or one that leaves the steps after it not run, is kept in the
  # cursor's data, so a run that ends there never reads as one that finished well.
  defp ended_on(state, outcome) do
    case EndedOn.unseen?(state, state.current, outcome) do
      true -> %{state | data: Map.put(state.data, "ended_on", outcome)} |> state.owner.ended(nil)
      false -> state.owner.ended(state, nil)
    end
  end

  defp human?(type) do
    case MishkaAutomation.Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module).kind == :human
      :error -> false
    end
  end

  defp refused(step, "rejected", %{"timeout" => true}), do: ended_card(step)
  defp refused(step, "timed_out", _output), do: ended_card(step)

  defp refused(step, "rejected", %{"note" => note}) when is_binary(note) and note != "",
    do:
      plain("default", gettext_noop("\"{$step}\" was rejected: {$note}"),
        step: step_name(step),
        note: String.trim_trailing(note, ".")
      )

  defp refused(step, "rejected", _output),
    do: plain("default", gettext_noop("\"{$step}\" was rejected"), step: step_name(step))

  defp ended_card(step),
    do:
      plain(
        "default",
        gettext_noop("Nobody answered \"{$step}\" in time, and an ended card is never approved"),
        step: step_name(step)
      )

  defp take(edge, state) do
    key = "#{edge.from}>#{edge.to}:#{edge.on}"
    taken = (get_in(state.data, ["edges", key]) || 0) + 1
    over(edge.max_visits && taken > edge.max_visits, edge, key, taken, state)
  end

  defp over(true, %{exhausted_to: nil, ends_at_cap: true} = edge, _key, _taken, state) do
    exhausted(state, edge)
    state.owner.ended(state, nil)
  end

  defp over(true, %{exhausted_to: nil} = edge, _key, _taken, state) do
    message =
      plain("default", gettext_noop("The loop from {$from} to {$to} reached its limit."),
        from: step_name(state.steps, edge.from),
        to: step_name(state.steps, edge.to)
      )

    fail(state, message)
  end

  defp over(true, edge, _key, _taken, state) do
    exhausted(state, edge)
    move(state, edge.exhausted_to)
  end

  defp over(_within, edge, key, taken, state) do
    state
    |> put_in_data(["edges", key], taken)
    |> move(edge.to, edge.max_visits && edge.from)
  end

  defp exhausted(state, edge) do
    :telemetry.execute([:mishka_cms, :automation_loop, :exhausted], %{}, %{
      site_id: state.run.site_id,
      run_id: state.run.id,
      from: edge.from,
      to: edge.to,
      exhausted_to: edge.exhausted_to
    })
  end

  # `back`, the step that sent the cursor back to `to`, or what the checks of `to` found, is kept
  # while `to` runs that round, so the step reads why (`MishkaAutomation.Engine.Step.sent_back/2`);
  # any other way in forgets it.
  defp move(state, to, back \\ nil) do
    visit = (get_in(state.data, ["visits", to]) || 0) + 1

    from = state.current

    state =
      state
      |> put_in_data(["visits", to], visit)
      |> put_in_data(["attempts", to], 1)
      |> came_back(to, back)
      |> Map.put(:current, to)

    state
    |> progress(boundary?(state, from) or boundary?(state, to))
    |> walk()
  end

  defp came_back(%{data: %{"back" => _kept}} = state, to, nil),
    do: update_in(state.data["back"], &Map.delete(&1, to))

  defp came_back(state, _to, nil), do: state

  defp came_back(state, to, %{"found" => _found} = back),
    do: put_in_data(state, ["back", to], back)

  defp came_back(state, to, from) do
    from = asked_back(state, from)
    put_in_data(state, ["back", to], %{"from" => from, "name" => step_name(state.steps, from)})
  end

  # A pipe's condition compiles to a step of its own, which only reads what the steps before it said:
  # the nearest one that is no condition is who sent the cursor back.
  defp asked_back(state, from, seen \\ []) do
    with true <- asks_only?(state.steps[from]),
         %{from: before} <- Enum.find(state.edges, &(&1.to == from and &1.from not in seen)) do
      asked_back(state, before, [from | seen])
    else
      _said_it -> from
    end
  end

  defp asks_only?(%{"type" => type} = step) when type in ["condition", "script"],
    do: Draft.made?(step)

  defp asks_only?(_step), do: false

  # Where the cursor is gets written only next to a step kept in a Durable record (an effect) and
  # before a card opens: between steps that are harmless to repeat it is written by the job's end,
  # and a job run again after a crash runs those steps again from the last boundary (ADR 0004,
  # 2026-12-11).
  defp progress(state, true), do: state |> state.owner.progress!() |> Map.put(:progressed, true)
  defp progress(state, false), do: state

  defp boundary?(state, id) do
    case Map.get(state.steps, id) do
      nil -> false
      step -> Piece.durable?(step)
    end
  end

  @doc "The edge from `from` on `on`, or nil."
  @spec edge(state(), String.t(), String.t()) :: map() | nil
  def edge(state, from, on), do: Enum.find(state.edges, &(&1.from == from and &1.on == on))

  @doc """
  Keeps a step's outcome and output in the cursor's data and counts it as done. A step a loop
  that keeps its rounds runs again (`keep_rounds`, `MishkaAutomation.Workflow.Draft`) also keeps
  every round under `rounds`, in order, each with its `round` (1 the first time), `outcome` and
  `output`; `outcome` and `output` stay the last round's. `words` is what the answer holds of marks of
  words from outside (`MishkaAutomation.Guard.Words.of_answer/4`), kept beside it.
  """
  @spec put_step(state(), String.t(), String.t(), term(), map() | nil) :: state()
  def put_step(state, id, outcome, output, words \\ nil) do
    answer = Words.kept_on(%{"outcome" => outcome, "output" => output}, words)

    state
    |> put_in_data(["steps", id], with_rounds(answer, state, id))
    |> Map.update!(:data, &Floor.brought(&1, words[:brought]))
    |> Map.update!(:data, &Map.delete(&1, "resume"))
    |> Map.update!(:steps_done, &(&1 + 1))
    |> Map.put(:last, output)
  end

  defp with_rounds(answer, %{steps: steps, data: data}, id) do
    case steps[id] do
      %{"keep_rounds" => true} ->
        round = Map.put(answer, "round", get_in(data, ["visits", id]) || 1)
        before = get_in(data, ["steps", id, "rounds"]) || []

        answer
        |> Words.of_rounds(before)
        |> Map.put("rounds", before ++ [round])

      _one ->
        answer
    end
  end

  @doc "Puts `value` at `[group, key]` of the cursor's data."
  @spec put_in_data(state(), [String.t()], term()) :: state()
  def put_in_data(state, [group, key], value) do
    data = Map.update(state.data, group, %{key => value}, &Map.put(&1, key, value))
    %{state | data: data}
  end

  @doc """
  Records the current step as settled when its owner ran it itself (a join), with `attributes`
  (`state`, `outcome`, `output`, `error`), and goes on with `then`, handed its step run; when the
  run ended meanwhile the cursor stops here (`settle/3`).
  """
  @spec record_step(state(), map(), (MishkaAutomation.StepRun.t() -> term())) :: term()
  def record_step(%{current: id, owner: owner} = state, attributes, then) do
    place = owner.place(state)

    piece = %{
      run_id: state.run.id,
      scope: place.scope,
      step: state.steps[id],
      visit: get_in(state.data, ["visits", id]) || 1,
      attempt: 1
    }

    recorded(state, piece, place, {Gate.of(piece.step, state.run.site_id), nil}, fn step_run ->
      settled(Map.put(state, :place, place), piece, step_run, attributes, then)
    end)
  end

  @doc "Moves the cursor to `to` (a new visit), writes where it is, and walks on."
  @spec jump(state(), String.t()) :: term()
  def jump(state, to), do: move(state, to)

  @doc "Fails the cursor with a sentence."
  @spec fail(state(), String.t()) :: term()
  def fail(state, message), do: state.owner.ended(state, message)

  defp wait(state) do
    state
    |> Map.update!(:data, &Map.delete(&1, "resume"))
    |> state.owner.waiting()
  end

  # The step run of a piece, written before it runs. The database writes it stopped when its run or
  # branch ended a moment before (`MishkaAutomation.StepRun :record`), and then nothing runs.
  defp recorded(state, piece, place, {facts, level_gate}, then) do
    MishkaAutomation.StepRun
    |> Ash.Changeset.for_create(
      :record,
      %{
        run_id: piece.run_id,
        branch_id: place.branch_id,
        step_id: piece.step["id"],
        type: piece.step["type"],
        visit: piece.visit,
        attempt: piece.attempt,
        key: Piece.key(piece.scope, piece.step["id"], piece.visit),
        execution_id: Piece.execution_id(piece),
        lane: Lane.of_step(piece.step),
        input: Map.get(piece, :input),
        risk_kind: Gate.kind(facts),
        risk_class: facts.risk_class,
        level_gate: level_gate,
        touched: Map.get(piece, :touched, []),
        tool: MishkaAutomation.Tools.Use.tool_of(piece.step)
      },
      state.opts
    )
    |> Ash.create!(upsert?: true, upsert_identity: :one_per_execution)
    |> case do
      %{state: stopped} when stopped in [:cancelled, :skipped] -> state.owner.over(state)
      step_run -> then.(step_run)
    end
  end

  # The time the piece's last call ran; nothing for a piece stopped before it ran.
  defp ran_ms(piece), do: Map.get(piece, :ran_ms, 0)

  @doc """
  Writes how `step_run` ended, and answers `{:ok, step_run}`, or `:over` when nothing may follow it
  any more: its run ended (a person stopped it, #319), its branch did, or the step run itself was
  stopped with one of them. The database decides that in the write (`:settle` of
  `MishkaAutomation.StepRun`), so of a stop and an answer in the same moment exactly one wins.

  With `effects` (a step whose effects are ours) it is `:settle_with_effects`, which writes them in
  the same transaction (`MishkaAutomation.Effect`): an answer that lost has none. What a step
  brought back too late is kept on its step run (`:late`), and the step's log says so.
  """
  @spec settle(map(), Ash.Resource.Record.t(), map()) :: {:ok, Ash.Resource.Record.t()} | :over
  def settle(state, step_run, attributes) do
    {action, input} = settling(attributes)

    step_run
    |> Ash.Changeset.for_update(action, input, state.opts)
    |> Ash.update()
    |> moved()
    |> case do
      {:ok, settled} -> {:ok, settled}
      :stale -> late(state, step_run, attributes)
    end
  end

  defp settling(%{effects: [_one | _more]} = attributes),
    do: {:settle_with_effects, Map.put(attributes, :finished_at, DateTime.utc_now())}

  defp settling(attributes),
    do: {:settle, attributes |> Map.delete(:effects) |> Map.put(:finished_at, DateTime.utc_now())}

  # The run's row or its branch's may be gone too (its workflow was deleted): nothing is kept then.
  defp late(state, step_run, attributes) do
    step_run
    |> Ash.Changeset.for_update(
      :late,
      attributes
      |> Map.take([:outcome, :output, :error, :ran_ms, :receipt_id])
      |> Map.put(:state, if(step_run.branch_id, do: :skipped, else: :cancelled)),
      state.opts
    )
    |> Ash.update()
    |> moved()
    |> case do
      {:ok, kept} -> Lines.step_late(state.run, state.steps[kept.step_id], kept)
      :stale -> :ok
    end

    :over
  end

  # Settles the step run of `piece` and goes on with `then`, unless the cursor is over.
  defp settled(state, piece, step_run, attributes, then) do
    case settle(state, step_run, Map.put(attributes, :ran_ms, ran_ms(piece))) do
      {:ok, settled} -> then.(settled)
      :over -> state.owner.over(state)
    end
  end

  defp over(state, piece, step_run, attributes) do
    :over = late(state, step_run, Map.put(attributes, :ran_ms, ran_ms(piece)))
    state.owner.over(state)
  end

  # A wait carries the key of the piece that opened it: a job that runs again (a crash before its
  # last write, then Oban's retry) gets the saved answer of the piece and finds its wait, so it
  # opens no second card and queues nothing again.
  # `then` goes on with it; a cursor whose run or branch ended opens none and is over.
  defp waited(state, piece, attributes, then) do
    {key, attributes} = Map.pop_lazy(attributes, :key, fn -> Piece.durable_id(piece) end)

    case with(
           nil <- opened(state, key),
           do: open_new(state, piece, Map.put(attributes, :key, key))
         ) do
      :over -> state.owner.over(state)
      wait -> then.(wait)
    end
  end

  # A person's card says whose words it asks about (`MishkaAutomation.Guard.Said`): what the step read, and
  # what it says itself that it read meanwhile.
  defp marked(%{decision: %{} = decision} = attributes, marks) do
    case Words.union(marks, Words.from(decision["touched"])) do
      [] -> attributes
      marks -> %{attributes | decision: Map.put(decision, "touched", marks)}
    end
  end

  defp marked(attributes, _none), do: attributes

  defp opened(state, key) do
    MishkaAutomation.Wait
    |> Ash.Query.for_read(:engine_read, %{}, state.opts)
    |> Ash.Query.filter(key == ^key)
    |> Ash.read_one!()
  end

  defp open_new(state, piece, attributes) do
    attributes =
      attributes
      |> Map.update(:until, nil, &earliest(&1, wait_cap(state, attributes)))
      |> marked(Map.get(piece, :touched, []))

    MishkaAutomation.Wait
    |> Ash.Changeset.for_create(
      :open,
      Map.merge(attributes, %{
        run_id: piece.run_id,
        branch_id: state.place.branch_id,
        step_id: piece.step["id"],
        visit: piece.visit
      }),
      state.opts
    )
    |> Ash.create()
    |> moved()
    |> case do
      {:ok, wait} -> opened_new(wait)
      :stale -> :over
    end
  end

  defp opened_new(wait) do
    :ok = wake_at(wait)

    :telemetry.execute(
      [:mishka_cms, :automation_wait, :opened],
      %{wait_ms: wait_ms(wait.until)},
      %{
        site_id: wait.site_id,
        run_id: wait.run_id,
        branch_id: wait.branch_id,
        step_id: wait.step_id,
        kind: wait.kind,
        purpose: wait.purpose
      }
    )

    wait
  end

  # A wait with a time queues its own `:expire` job for that time, so a delay of ten seconds ends
  # after ten seconds; the trigger's scheduler (every minute) stays as the net under a lost job.
  defp wake_at(%{until: nil}), do: :ok

  defp wake_at(wait) do
    AshOban.run_trigger(wait, :expire, scheduled_at: wait.until)
    :ok
  end

  # A person's card keeps its own expiry when the run does not count time waiting for a person
  # (`MishkaAutomation.Settings.Defaults`, `runs.count_waiting`): only a branch's own limit holds it, as
  # it holds a budget wait and one for something missing or outside, whatever that setting says.
  # Every other wait ends by the cursor's nearest limit.
  defp wait_cap(%{run: %{waiting_counts: false}} = state, %{kind: :decision}),
    do: state |> Map.get(:branch) |> branch_deadline()

  defp wait_cap(state, %{purpose: purpose}) when purpose in [:budget, :needs, :outside],
    do: state |> Map.get(:branch) |> branch_deadline()

  defp wait_cap(state, _attributes), do: state.owner.deadline(state)

  defp branch_deadline(%{deadline_at: deadline}), do: deadline
  defp branch_deadline(_none), do: nil

  defp earliest(until, nil), do: until
  defp earliest(nil, deadline), do: deadline

  defp earliest(until, deadline),
    do: if(DateTime.compare(until, deadline) == :gt, do: deadline, else: until)

  defp wait_ms(nil), do: 0
  defp wait_ms(until), do: max(DateTime.diff(until, DateTime.utc_now(), :millisecond), 0)

  @doc """
  What a sandbox run does with `step` instead of the default (`MishkaAutomation.Engine.Sandbox`):
  the run's own stand-in for it (`MishkaAutomation.Run`'s `stand_ins`), else the answer its author
  picked in the Builder (`%{"outcome" => ..., "output" => ...}`) or `%{"mode" => "run"}` for "Run
  it for real". Nil for a real run, or a step left to the default. A trial of an eval suite has its
  own answers, whatever the author picked (`MishkaAutomation.Engine.Trial.stand_in/2`).
  """
  @spec stand_in(map(), map()) :: map() | nil
  def stand_in(%{trial_of_id: id} = run, step) when is_binary(id), do: Trial.stand_in(run, step)

  def stand_in(%{sandbox: true} = run, %{"id" => id} = step) do
    Map.get(run.stand_ins || %{}, id) || choice(step["sandbox"])
  end

  def stand_in(_run, _step), do: nil

  defp choice(%{"mode" => "answer"} = choice),
    do: %{"outcome" => choice["outcome"], "output" => choice["output"] || %{}}

  defp choice(%{"mode" => "run"}), do: %{"mode" => "run"}
  defp choice(_choice), do: nil
end
