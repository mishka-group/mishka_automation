# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.StepChecks do
  @moduledoc """
  The checks of a live step (#336): once the step made its output, and before any next step reads
  it, each check of its list (`MishkaAutomation.Workflow.Step.Check`) reads the run as it stands and
  answers one verdict (`MishkaAutomation.Evals.Verdict`), as it does for an example of a suite
  (`MishkaAutomation.Evals.Grading`). `MishkaAutomation.Engine.Walk` asks `look/4` and does what
  it answers:

    * `:go`: every check passed, was not for this output, or only writes down what it found;
    * `{:again, back}`: a check that holds the step failed, and the step is asked to fix it, with
      what was found (`back`, `MishkaAutomation.Engine.Step.sent_back/2`): a step of a model that is safe to
      run again, up to the site's "Fix rounds after a failed check"
      (`MishkaAutomation.Settings.SiteLimits.fix_rounds/1`);
    * `{:ask, asked}`: a person decides on `card`: the fix rounds are used, the step cannot fix it, the
      check asks a person, or it had no answer. They let it go on, stop the run, or have a step that
      can fix it try once more with their words (`back/2`), while the run may be sent back. A check with no result (it took too long, a site did not
      answer) holds the step as a failed one does, and is told as "unknown";
    * `:wait`: every check that holds the step says that a person is asked about the same already
      (`held/3` of `MishkaAutomation.Evals.Grader`): the run waits at the step, with no card of its own.

  A judge (`MishkaAutomation.Evals.Judged`) only writes down what it found until its record with the
  site's people says that its word counts, and what it costs is the run's.

  A line that names a pack is opened first (`MishkaAutomation.Evals.Packs.expand/2`, #337), and a pack
  that is switched off says so in the log. What the checks found is kept
  (`MishkaAutomation.Evals.Findings.note/4`): a check whose every finding is known keeps nothing, is not
  asked to be fixed and is told by one line.

  A step whose work has a place of its own (a coding agent's) says what the checks of code found there
  (`c:MishkaAutomation.StepType.place_checks/2`). They are kept beside the step's own and stop nothing: the
  step's outcome has them in it.

  A sandbox run fixes as a live one and is never held by a card: what was found is written down and
  it goes on. A step it only wrote down has no output, so nothing is checked.

  Every verdict is a row (`MishkaAutomation.StepCheck`), written in one insert, and a line of the
  step's log when it did not pass (`check_warn`, else `check_info`: the log's Checks chip). A piece
  that was held keeps what was found (`held` of `MishkaAutomation.StepRun`), one update. What the checks of a step came to is kept in the run's data
  (`"checked"`), so a later card says "2 checks passed" with no query. A step without checks
  costs nothing: no query, no line.

  The checks run beside each other under the evals' task supervisor, each with its own time
  (`timeout_seconds`), so one that hangs or breaks says so and stops no other.

  ## Telemetry

  `[:mishka_cms, :automation_step_checks, :done]`: `passed`, `failed`, `unknown`, `skipped` and `ms`,
  with `site_id`, `run_id`, `step_id`, `round` and `went` (`:go`, `:again`, `:wait` or `:ask`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Evals.{Findings, Grader, Grading, OfRun, Packs, Runner, Trial, Verdict}
  alias MishkaAutomation.Guard.{Floor, Words}
  alias MishkaAutomation.{Plugins, StepCheck, StepType}
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.Tools.Handed

  @said 10
  @models [:ai, :agent]

  @typedoc "What the engine does next, and the lines the step's log gets."
  @type answer :: {:go | :wait | {:again, map()} | {:ask, map()}, state :: map(), log :: [map()]}

  @doc "The checks `step` (as a run reads it) has."
  @spec of(map()) :: [map()]
  def of(%{"checks" => [_one | _more] = checks}), do: checks
  def of(_step), do: []

  @doc """
  Reads the output `done` (`outcome`, `output`, `recorded`) of `piece` with its step's checks; `state`
  is the cursor's, the output already in its data.
  """
  @spec look(map(), map(), map(), map()) :: answer()
  def look(state, %{step: step}, step_run, done) do
    case {of(step), beside(step, done)} do
      {[], []} -> {:go, state, []}
      _some when done.recorded -> {:go, state, []}
      {checks, beside} -> looked(checks, beside, state, step, step_run, done)
    end
  end

  # What checked the work where it was made, before the step ended.
  defp beside(%{"type" => type} = step, done) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         true <- function_exported?(module, :place_checks, 2) do
      module.place_checks(step["settings"] || %{}, done.output || %{})
    else
      _none -> []
    end
  end

  defp beside(_step, _done), do: []

  defp looked(checks, beside, state, step, step_run, done) do
    started = System.monotonic_time(:millisecond)
    round = round(state, step)
    {checks, off} = Packs.expand(checks, state.run.site_id)
    given = state.owner.given(state)

    read =
      checks
      |> Enum.zip(verdicts(checks, data(given, step, done), of_run(state, step, round, given)))
      |> Enum.map(&warns/1)
      |> Kernel.++(Enum.map(beside, &stamped(&1, round)))
      |> then(&Findings.note(state, step, &1, done))

    :ok = StepCheck.write(state, step_run, read, round, done.output)
    went = read |> went(state, step, round) |> asked_already(read, state, step)
    :ok = hold(went, read, state, step_run)

    told(read, state, step, %{
      round: round,
      went: went,
      ms: System.monotonic_time(:millisecond) - started
    })

    {answer(went, read, step, done, state, round), kept(state, step, read, round, went),
     lines(read, off, step, round)}
  end

  # The piece they read says that it was held, and why.
  defp hold(:go, _read, _state, _step_run), do: :ok

  defp hold(_kept, read, state, step_run) do
    held = read |> found() |> Enum.join(" ") |> String.slice(0, 500)

    step_run
    |> Ash.Changeset.for_update(:hold, %{held: held}, state.opts)
    |> Ash.update!()

    :ok
  end

  # The step's outcome has it in it already, so it stops nothing a second time.
  defp stamped({%{"check" => key} = check, answer}, round) do
    stamp = %{check: key, check_version: "1", source: :code, must: true, try: round}
    {:ok, verdict} = Verdict.stamped(answer, Map.put(stamp, :ms, answer[:ms]))
    {Map.put(check, "when_fails", "note"), verdict}
  end

  # A judge with no record yet stops nothing, whatever the step asked of it.
  defp warns({check, %{counts: false} = verdict}),
    do: {Map.put(check, "when_fails", "note"), verdict}

  defp warns(counted), do: counted

  defp round(state, %{"id" => id}), do: get_in(state.data, ["fixing", id]) || 1

  # How many of its tries a person asked for on its card ("Try again").
  defp by_hand(state, %{"id" => id}), do: get_in(state.data, ["by_hand", id]) || 0

  @doc "Whether a check still holds a step of a run with this `data`: a person let it go on."
  @spec open?(map()) :: boolean()
  def open?(data),
    do: Enum.any?(data["checked"] || %{}, fn {_step, counts} -> (counts["open"] || 0) > 0 end)

  ## Asking them

  @doc """
  What the checks of `step` say of `done` (`outcome`, `output`), an answer its run never had: a draft's in
  shadow (`MishkaAutomation.Learning.Shadow`). `given` is what the run's steps answered, as a check reads
  them (`input`, `steps`, each with its marks of words from outside), `context` its `site_id`, its `actor` and
  the `steps` of its workflow. Nothing is kept and no run is held.
  """
  @spec judge(map(), %{outcome: String.t(), output: map() | nil}, map(), map()) ::
          [{map(), Verdict.t()}]
  def judge(step, done, given, %{site_id: site_id, actor: actor} = context) do
    {checks, _off} = step |> of() |> Packs.expand(site_id)

    context = %{
      step: step["id"],
      site_id: site_id,
      run_id: nil,
      workflow_id: nil,
      actor: actor,
      hosts: may_open(step["id"], context[:steps] || [], given, []),
      example: nil,
      try: 1
    }

    Enum.zip(checks, verdicts(checks, data(given, step, done), context))
  end

  @doc """
  How an answer came out of its checks, from their `statuses`: it failed when one did, and is unknown when
  one had no answer or none was for it.

      iex> import MishkaAutomation.Engine.StepChecks
      iex> for statuses <- [[:pass, :skipped], [:no_result, :fail], [:pass, :no_result], []], do: came(statuses)
      [:pass, :fail, :unknown, :unknown]
  """
  @spec came([atom()]) :: :pass | :fail | :unknown
  def came(statuses) do
    cond do
      :fail in statuses -> :fail
      :no_result in statuses or :pass not in statuses -> :unknown
      true -> :pass
    end
  end

  defp of_run(state, step, round, given),
    do: %{
      hosts: hosts(state, step, given),
      step: step["id"],
      site_id: state.run.site_id,
      run_id: state.run.id,
      workflow_id: state.run.workflow_id,
      run: state.run,
      group_budgets: step["group_budgets"],
      actor: Map.get(state, :run_actor),
      example: nil,
      try: round
    }

  defp hosts(%{data: data, run: run, owner: owner} = state, %{"id" => id}, given) do
    vouched = Floor.vouched_at(data, if(owner.place(state).branch_id, do: run.data))
    may_open(id, Map.values(state.steps), given, vouched)
  end

  # The hosts a check may ask about an answer that holds words from outside nobody vouched for; nil for any.
  defp may_open(id, steps, given, vouched) do
    case ["steps.#{id}"] |> Words.at_paths(given) |> Floor.unread(vouched) do
      [] -> nil
      _marks -> Floor.hosts(steps, given, vouched)
    end
  end

  defp verdicts(checks, data, %{try: round} = context) do
    prepared =
      checks
      |> Enum.map(&%{check: &1["check"]})
      |> Grading.prepared(Map.put(context, :writers, OfRun.writers(data)))

    checks
    |> Enum.map(&start(&1, data, context, prepared))
    |> Enum.map(&answered(&1, round))
  end

  defp start(check, data, %{try: round} = context, prepared) do
    ready =
      Grading.ready(
        %{check: check["check"], options: options(check, context.step), must: true},
        prepared
      )

    task =
      Task.Supervisor.async_nolink(Runner.tasks(), fn ->
        Grading.verdict(ready, data, context, round)
      end)

    {task, ready, System.monotonic_time(:millisecond), (check["timeout_seconds"] || 30) * 1_000}
  end

  defp options(%{"check" => key} = check, step_id) do
    given = check["options"] || %{}

    case Plugins.fetch(:checks, key) do
      {:ok, grader} -> Grader.of_step(grader, given, step_id)
      :error -> given
    end
  end

  defp answered({task, ready, started, longest}, round) do
    left = max(longest - since(started), 0)

    case Task.yield(task, left) || Task.shutdown(task, :brutal_kill) do
      {:ok, verdict} -> verdict
      nil -> Grading.unanswered(ready, late(div(longest, 1_000)), round, since(started))
      {:exit, _reason} -> Grading.unanswered(ready, stopped(), round, since(started))
    end
  end

  defp since(started), do: System.monotonic_time(:millisecond) - started

  defp late(seconds),
    do:
      plain("default", gettext_noop("It had no answer in its {$seconds} seconds."),
        seconds: seconds
      )

  defp stopped, do: plain("default", gettext_noop("It stopped before it answered."), [])

  # The run's data as the steps read it, with this step as a check of an example finds it, what it
  # made under `output` and the receipt of what it changed.
  defp data(given, %{"id" => id, "type" => type} = step, done) do
    own =
      Trial.step_read(
        %{type: type, outcome: done.outcome, output: done.output},
        step["name"],
        step
      )

    given
    |> put_in([Access.key("steps", %{}), id], own)
    |> Map.merge(%{"output" => own["output"], "receipt" => done[:receipt_id]})
  end

  ## What comes next

  defp went(read, state, step, round) do
    held = for {check, verdict} <- read, open?(check, verdict), do: {check["when_fails"], verdict}

    cond do
      held == [] -> :go
      fixes?(held, state, step, round) -> :again
      state.run.sandbox -> :go
      true -> :ask
    end
  end

  # A person is asked, unless every check that holds the step says that somebody is asked already.
  defp asked_already(:ask, read, state, step) do
    held =
      for {check, verdict} <- read,
          open?(check, verdict),
          do: held(check, verdict, step, context(state))

    if held != [] and Enum.all?(held, &(&1 == :wait)), do: :wait, else: :ask
  end

  defp asked_already(went, _read, _state, _step), do: went

  defp held(%{"check" => key}, %{status: :fail} = verdict, step, context) do
    with {:ok, grader} <- Plugins.fetch(:checks, key),
         true <- function_exported?(grader, :held, 3) do
      grader.held(step, verdict, context)
    else
      _says_nothing -> :ask
    end
  end

  defp held(_check, _no_result, _step, _context), do: :ask

  @doc "The card of the checks that held `step` was answered: each grader that asks to hear it does."
  @spec answered(map(), map(), :let_through | :stopped) :: :ok
  def answered(state, step, how) do
    for %{"check" => key} <- of(step),
        {:ok, grader} <- [Plugins.fetch(:checks, key)],
        function_exported?(grader, :answered, 3),
        do: :ok = grader.answered(step, how, context(state))

    :ok
  end

  defp context(%{run: run}),
    do: %{site_id: run.site_id, run_id: run.id, workflow_id: run.workflow_id}

  # It fails, or nobody knows: either one keeps the step, unless it is known or only written down.
  defp open?(%{"known" => true}, _verdict), do: false
  defp open?(%{"when_fails" => "note"}, _verdict), do: false
  defp open?(_check, %{status: status}), do: status in [:fail, :no_result]

  defp fixes?(held, state, step, round) do
    Enum.all?(held, &(elem(&1, 0) == "hold")) and
      Enum.any?(held, &(elem(&1, 1).status == :fail)) and fixable?(step, state) and
      round <= SiteLimits.fix_rounds(state.run.site_id)
  end

  # A step of a model that is safe to run again.
  defp fixable?(%{"type" => type} = step, state),
    do: model?(type) and StepType.repeat(step, state.run.site_id) != :unsafe

  defp model?(type) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module).kind in @models
      :error -> false
    end
  end

  defp answer(went, _read, _step, _done, _state, _round) when went in [:go, :wait], do: went

  defp answer(:again, read, step, _done, _state, round),
    do: {:again, %{"name" => step["name"], "found" => found(read), "round" => round + 1}}

  defp answer(:ask, read, step, done, state, round),
    do:
      {:ask,
       %{
         card: card(read, step, done, state, round),
         found: found(read),
         round: round,
         by_hand: by_hand(state, step)
       }}

  @doc """
  What sends the step `step` back to its work when a person answered its checks' card (`review`, with
  the `found` and `round` of `{:ask, asked}`) with "Try again": their `note` first, then what the
  checks found.
  """
  @spec back(map(), map(), String.t()) :: map()
  def back(step, %{"found" => found, "round" => round}, note) do
    said = plain("default", gettext_noop("A person says: {$note}"), note: note)
    %{"name" => step["name"], "found" => [said | found], "round" => round + 1}
  end

  @doc """
  Whether a new try of `step` on `site_id` only asks its model again: a step of a model that changes
  nothing itself nor through a tool. The yes that let it run covers its fix rounds.
  """
  @spec only_asks?(map(), String.t() | nil) :: boolean()
  def only_asks?(%{"type" => type} = step, site_id) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} ->
        Plugins.values(module).kind in @models and
          StepType.effect(module, step, site_id) == :none and
          StepType.reach(%{type: type, settings: step["settings"]}, site_id) == :none

      :error ->
        false
    end
  end

  defp kept(state, %{"id" => id}, read, round, went) do
    counts = Enum.frequencies_by(read, fn {_check, verdict} -> verdict.status end)

    checked = %{
      "passed" => Map.get(counts, :pass, 0),
      "open" => Map.get(counts, :fail, 0) + Map.get(counts, :no_result, 0),
      "round" => round
    }

    state = put(state, "checked", id, checked)
    if went == :again, do: put(state, "fixing", id, round + 1), else: forget(state, id)
  end

  defp put(state, group, id, value) do
    data = Map.update(state.data, group, %{id => value}, &Map.put(&1, id, value))
    %{state | data: data}
  end

  # The next visit of the step (a loop) begins its fix rounds anew.
  defp forget(state, id), do: state |> without("fixing", id) |> without("by_hand", id)

  defp without(state, group, id) do
    case state.data do
      %{^group => %{^id => _count} = counts} ->
        %{state | data: Map.put(state.data, group, Map.delete(counts, id))}

      _none ->
        state
    end
  end

  ## Its words

  @doc """
  What the checks that did not pass found, one line each, for a person or for the model that is
  asked again: the check's name, its sentence, and the places it names. One that is only written
  down says that it is only a warning, one with no answer that it is unknown. What is known is left out.
  """
  @spec found([{map(), Verdict.t()}]) :: [String.t()]
  def found(read) do
    for {check, %{status: status} = verdict} <- read,
        status in [:fail, :no_result],
        check["known"] != true do
      [named(check, status), ": ", verdict.reason | places(verdict)] |> IO.iodata_to_binary()
    end
  end

  defp named(%{"when_fails" => "note"} = check, _status),
    do: plain("default", gettext_noop("{$check} (only a warning)"), check: label(check))

  defp named(check, :no_result),
    do: plain("default", gettext_noop("{$check} (unknown)"), check: label(check))

  defp named(check, :fail), do: label(check)

  # A check that names each place it found something says them, at most ten.
  defp places(%{evidence: evidence}) do
    said = places_of(evidence)
    if said == [], do: [], else: [" ", Enum.join(said, "; ")]
  end

  @doc "The places the `evidence` of a check names, each with what it found there, at most ten."
  @spec places_of(map() | nil) :: [String.t()]
  def places_of(%{"problems" => [_one | _more] = problems}),
    do: for(%{"said" => said} = problem <- Enum.take(problems, @said), do: place(problem, said))

  def places_of(_none), do: []

  defp place(%{"where" => where}, said) when is_binary(where) and where != "",
    do: "#{where}: #{said}"

  defp place(_problem, said), do: said

  @doc "The name of `check` as a person reads it (`MishkaAutomation.Evals.Findings.name/1`)."
  @spec label(map()) :: String.t()
  def label(check), do: Findings.name(check)

  @doc "The name of the check a row of `MishkaAutomation.StepCheck` is of."
  @spec named(StepCheck.t()) :: String.t()
  def named(%{name: name}) when is_binary(name) and name != "", do: name
  def named(%{check: key}), do: label(%{"check" => key})

  defp card(read, step, done, state, round) do
    found = found(read)

    %{
      kind: "approval",
      review: "checks",
      outcome: done.outcome,
      title:
        plain("default", gettext_noop("Go on after \"{$step}\", though its checks did not pass?"),
          step: step["name"]
        ),
      prompt: keeps(read),
      body: Enum.join(tried(round, by_hand(state, step)) ++ found, "\n"),
      look:
        done.output
        |> Lines.received()
        |> written()
        |> Map.reject(fn {_name, value} -> value in [nil, "", [], %{}] end)
        |> Handed.ordered()
        |> Handed.listed(gettext("What the step made")),
      why: why(read, step, state, round),
      answered_by: ["role:publisher"],
      expires_at: nil
    }
    |> Map.merge(try_again(step, state))
  end

  # "Try again" is for a step that reads the person's words: the run's own limit says whether it may
  # (`MishkaAutomation.Decisions.Card`).
  defp try_again(step, state) do
    case fixable?(step, state) do
      true -> %{back_to: [%{"id" => step["id"], "name" => step["name"]}]}
      false -> %{back_to: [], may_send_back: false}
    end
  end

  # Why a person is asked: a check of the step asks one, or it keeps the step and the step had its
  # rounds, had none, or got no answer to fix.
  defp why(read, step, state, round) do
    held = for {check, verdict} <- read, open?(check, verdict), do: {check["when_fails"], verdict}

    cond do
      Enum.any?(held, &(elem(&1, 0) == "ask")) ->
        gettext("A check of this step asks a person before the run goes on.")

      not Enum.any?(held, &(elem(&1, 1).status == :fail)) ->
        gettext("A check that keeps this step from going on had no answer, so a person decides.")

      not fixable?(step, state) ->
        gettext(
          "A check keeps this step from going on, and the step cannot fix it itself, so a person decides."
        )

      own(round, by_hand(state, step)) == 0 ->
        gettext(
          "A check keeps this step from going on, and this site gives a step no round to fix it, so a person decides."
        )

      true ->
        gettext(
          ".input {$count :number}\n.match $count\none {{A check keeps this step from going on, and its one round to fix it is used, so a person decides.}}\n* {{A check keeps this step from going on, and its {$count} rounds to fix it are used, so a person decides.}}",
          count: own(round, by_hand(state, step))
        )
    end
  end

  defp written(%{} = output), do: Map.drop(output, ["card", "made", "usage"])
  defp written(output), do: %{"output" => output}

  # Its own rounds and the tries a person asked for, a line each.
  defp tried(round, by_hand), do: by_itself(own(round, by_hand)) ++ by_person(by_hand)

  defp own(round, by_hand), do: round - 1 - by_hand

  defp by_itself(0), do: []

  defp by_itself(count),
    do: [
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{The step tried to fix it once by itself.}}\n* {{The step tried to fix it {$count} times by itself.}}"
        ),
        count: count
      )
    ]

  defp by_person(0), do: []

  defp by_person(count),
    do: [
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{A person asked for 1 more try.}}\n* {{A person asked for {$count} more tries.}}"
        ),
        count: count
      )
    ]

  @doc """
  How many checks keep the step: those that failed, and those nobody knows about, a sentence each.
  """
  @spec keeps([{map(), Verdict.t()}]) :: String.t()
  def keeps(read) do
    open = for {check, verdict} <- read, open?(check, verdict), do: verdict.status

    case {Enum.count(open, &(&1 == :fail)), Enum.count(open, &(&1 == :no_result))} do
      {0, unknown} ->
        plain(
          "default",
          gettext_noop(
            ".input {$count :number}\n.match $count\none {{1 check is unknown: it had no answer, so the step waits.}}\n* {{{$count} checks are unknown: they had no answer, so the step waits.}}"
          ),
          count: unknown
        )

      {failed, 0} ->
        failed(failed)

      {failed, unknown} ->
        more =
          plain(
            "default",
            gettext_noop(
              ".input {$count :number}\n.match $count\none {{1 more is unknown: it had no answer.}}\n* {{{$count} more are unknown: they had no answer.}}"
            ),
            count: unknown
          )

        failed(failed) <> " " <> more
    end
  end

  defp failed(count),
    do:
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{1 check keeps this step from going on.}}\n* {{{$count} checks keep this step from going on.}}"
        ),
        count: count
      )

  # One line for each check that did not pass, one for all that did and one for all that is known.
  defp lines(read, off, step, round) do
    passed = Enum.count(read, fn {_check, verdict} -> verdict.status == :pass end)
    failed = for line <- found(read), do: %{level: "warn", message: line}
    lines = passed(passed) ++ failed ++ known(Enum.count(read, &known?/1)) ++ off(off)
    meta = Map.merge(%{"round" => round}, judged(read))

    Enum.with_index(lines, fn line, index ->
      Map.merge(line, %{
        kind: "check_#{line.level}",
        key: "check:#{step["id"]}:#{round}:#{index}",
        meta: meta
      })
    end)
  end

  # A judge says yes or no, never a score (ADR 0078): how many of them said yes.
  defp judged(read) do
    case for {_check, %{source: :judge} = verdict} <- read, do: verdict.status do
      [] ->
        %{}

      said ->
        %{"judges" => length(said), "judges_passed" => Enum.count(said, &(&1 == :pass))}
    end
  end

  defp known?({check, _verdict}), do: check["known"] == true

  defp known(0), do: []

  defp known(count) do
    message =
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{1 check found only what is known, so it stops nothing}}\n* {{{$count} checks found only what is known, so they stop nothing}}"
        ),
        count: count
      )

    [%{level: "info", message: message}]
  end

  defp off(packs) do
    for name <- packs do
      %{
        level: "warn",
        message:
          plain("default", gettext_noop("Not checked by \"{$pack}\": the pack is switched off"),
            pack: name
          )
      }
    end
  end

  defp passed(0), do: []
  defp passed(count), do: [%{level: "info", message: passed_text(count)}]

  @doc "\"2 checks passed\", as the log and a later card say it."
  @spec passed_text(pos_integer()) :: String.t()
  def passed_text(count),
    do:
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{1 check passed}}\n* {{{$count} checks passed}}"
        ),
        count: count
      )

  defp told(read, state, step, %{round: round, went: went, ms: ms}) do
    counts = Enum.frequencies_by(read, fn {_check, verdict} -> verdict.status end)

    :telemetry.execute(
      [:mishka_cms, :automation_step_checks, :done],
      %{
        passed: Map.get(counts, :pass, 0),
        failed: Map.get(counts, :fail, 0),
        unknown: Map.get(counts, :no_result, 0),
        skipped: Map.get(counts, :skipped, 0),
        ms: ms
      },
      %{
        site_id: state.run.site_id,
        run_id: state.run.id,
        step_id: step["id"],
        round: round,
        went: went
      }
    )
  end
end
