# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Lines do
  @moduledoc """
  The sentences the engine writes in a run's journal and in its steps' logs (#57), each one row
  through `MishkaAutomation.Engine.Journal.write_many/2`; a step's log lines and its "done" line
  are one insert. A step's line carries its step run, so the step's Log
  tab lists it; the kinds in `MishkaAutomation.RunEvent.journal_kinds/0` are listed in the run's
  journal too, so one row serves both.

  | Kind | When | Sentence |
  |---|---|---|
  | `run_started` | the run's first job | "Run started by {who}" (" in the sandbox") |
  | `step_started` | a piece is about to run | "{step}: started" ("try {n}" from the second attempt) |
  | `step_done` | a step answered | "{step}: done", or "{step}: ended: no tools" on an outcome that did not go well; a person's step says who answered and how ("{step}: {who} approved", "rejected", "answered", "asked for changes") or "{step}: the card ended with no answer. {what followed}" (`MishkaAutomation.Decisions.Card.expired_text/1`); in the sandbox "recorded, not done", "answered by the sandbox" for a person's step, or "answered by its stand-in" |
  | `step_done` | a step's checks kept it | "{step}: held by its checks, it is asked to fix this, round {n}", or "a person decides" |
  | `check_known` | a person marked what a check found as known | "{step}: {who} marked "{finding}" as known: {why}" |
  | `check_info`, `check_warn` | the checks of a step answered | "{step}: 2 checks passed", "{step}: {what one found}" |
  | `step_retried` | a step failed and is tried again | "{step} failed: {error}. Try {n} starts in {s} seconds." |
  | `step_failed` | a step failed for good | "{step} failed: {error}" |
  | `step_waiting` | a step waits for a timer, for the run it started, for room in a budget, or for a tool that is off | "{step}: waits until {time}", "{step}: started another workflow's run and waits for it to end", "{step}: {what holds it} The run keeps its place." |
  | `step_started` | what held a step in a budget has room again | "{step}: goes on" |
  | `log_debug`, `log_info`, `log_warn`, `log_error` | a step answered lines to write (`log:`, `MishkaAutomation.StepType.Log`) | "{step}: {its line}", at the level it named |
  | `wait_opened` | a step asks a person | "{step}: a card was sent. The run is parked." |
  | `step_late` | a step ended after its run was stopped, or its group ended without it | "{step}: ended after the run had stopped it. Nothing followed." |
  | `card_answered` | a step goes on after a card that is not a person's step's own (the level's gate, an agent's tools) | "{step}: {who} approved the card", "{step}: {who} read the words from outside and let the run go on" ("I read it, go on"), "{step}: {who} rejected the card: {their words}", "{step}: nobody answered the card in time" |
  | `tool_called`, `tool_slow`, `tool_refused`, `tool_failed` | a tool a step called has answered (`tool_called/3`), at once | "{tool} answered in {ms} ms through {server}", "{tool} failed: {why}" |
  | `agent_session`, `agent_failed`, `agent_stopped` | the coding agent a step waits for is done (`MishkaAutomation.Run.SiteLines`) | "{agent} finished its session: 14 turns, $0.58", or that it told no turns and no cost |
  | `chunk_step` | a step of a for-each's chunk ran | "{step}: {n} items of chunk {key}, {failed} failed" (one line per chunk, never per item) |
  | `gate_opened`, `gate_closed` | a group opens its branches, its join reads them | "{step}: {n} branches started", "{step}: {ok} of {n} branches ended well" |
  | `run_resumed` | a person sends the run back to a step | "Sent back to {step}", with what the person said: "Sent back to {step}: {note}" |
  | `server_stopped` | a job was cut by a restart, or the one before it was lost with its server (`MishkaAutomation.Engine.Restart`) | "The server stopped while "{step}" worked. The run goes on from there." |
  | `run_restarted` | "Run again from this step" begins a new run there | "Started again from {step}" |
  | `run_finished`, `run_failed`, `run_cancelled` | the run ends | "Run finished well", "Run finished with a warning" (the run's `warned`), "{error}. The run stopped." |
  | `run_cancelled` | a person refused a step and nothing follows that answer | "{reason}. The run was stopped." |
  | `card_passed` | a card nobody answered in time went to the next person or the owner | "Nobody answered "{card}" in time: it went to {who}, until {time}" |

  `meta` keeps what a page may draw beside the sentence (the attempt, the outcome, how long it
  ran, whether the act was real or only written down); never a setting or a secret.

  Each line of one moment carries a key (the run's start and end, a step run's start, end, card or
  wait, a gate's opening and close, a round sent back): a job that runs again after a crash
  writes the same lines, and each is kept once (`MishkaAutomation.Engine.Journal.write/3`, `:key`).

  A line that cannot be written is logged and the run goes on: the journal tells, it never decides.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Logger

  alias MishkaAutomation.Engine.Journal
  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.{People, PipeKind, StepType}
  alias MishkaAutomation.Run.SiteLines
  alias MishkaAutomation.SiteClock

  import MishkaAutomation.Engine.Helpers, only: [step_name: 1]

  @max 1_900
  # "passage" and "passed" are plain words.
  @secret ~r/pass(?!(?:ages?|ed)(?![a-z]))|secret|token|authori[sz]ation|cookie|api[-_]?key|private[-_]?key|signature|credential/i

  # A count of tokens a model read or wrote is no token: a whole number under one of these names, or
  # one left empty.
  @counts ~w(max_tokens judge_max_tokens most_tokens budget_tokens tokens tokens_in tokens_out
             input_tokens output_tokens reasoning_tokens cached_tokens cache_read_tokens
             cache_write_tokens cache_creation_tokens)

  # `name: value`, `name=value` and `"name" => "value"` in a text, for a name that reads like a
  # secret. "Checks passed: 3" is no password, so `pass` counts only as a whole word here.
  @secret_in_text ~r/(?<![\w-])([\w-]*(?:password|passwd|passphrase|\bpass\b|secret|token|authori[sz]ation|cookie|api[-_]?key|private[-_]?key|signature|credential)[\w-]*+)(\\?["']?\s*(?:=>|[:=])\s*)("[^"]*"|'[^']*'|\[[^\]]*\]|\{[^}]*\}|(?:Bearer|Basic)\s+[^\s,;"']+|[^\s,;&"'}\]]+)/i

  @doc "The run's first job: who started it, and whether in the sandbox."
  @spec run_started(MishkaAutomation.Run.t()) :: :ok
  def run_started(run) do
    {who, unnamed} = started_by(run)

    message =
      case run.sandbox do
        true -> plain("default", gettext_noop("Run started by {$who}, in the sandbox"), who: who)
        false -> plain("default", gettext_noop("Run started by {$who}"), who: who)
      end

    meta = %{"sandbox" => run.sandbox, "started_by_kind" => to_string(run.started_by_kind)}
    write(run, "run_started", message, nil, Map.merge(meta, unnamed), "run_started")
  end

  @doc "A piece of `step` is about to run as `step_run`."
  @spec step_started(map(), map(), map()) :: :ok
  def step_started(run, step, %{attempt: 1} = step_run),
    do:
      write(
        run,
        "step_started",
        plain("default", gettext_noop("{$step}: started"), step: step_name(step)),
        step_run,
        at(step_run),
        once("step_started", step_run)
      )

  def step_started(run, step, step_run) do
    message =
      plain("default", gettext_noop("{$step}: try {$try} started"),
        step: step_name(step),
        try: step_run.attempt
      )

    write(run, "step_started", message, step_run, at(step_run), once("step_started", step_run))
  end

  @levels ~w(debug info warn error)

  @doc """
  The lines a step answered under `log:` (`%{level:, message:}`, a level among `debug`, `info`,
  `warn` and `error`, `info` for any other), each written on `step_run` as `log_<level>`, so its
  step's log and the run's journal list it, in one insert. Each is kept once per step run.
  `step_done/8` writes them with the step's "done" line instead, when the step went on.

  A line may name a `kind` of its own that starts with `model_` (an AI step's `model_call`,
  counted by the log's Models chip, `MishkaAutomation.Run.Log`), or `check_info` and `check_warn` (what
  a step's checks said, the Checks chip), and a `meta` map kept beside its
  level; any other kind is written as `log_<level>`. A line with a `key` is kept once in the run
  whichever piece of its step writes it, not once per step run (an agent's line of one turn).
  """
  @spec step_log(map(), map(), map(), [map()]) :: :ok
  def step_log(run, step, step_run, lines), do: write_lines(run, log_lines(step, step_run, lines))

  defp log_lines(step, step_run, lines) when is_list(lines) do
    lines
    |> Enum.with_index()
    |> Enum.map(fn {line, index} ->
      level = level(line_value(line, :level))

      message =
        plain("default", gettext_noop("{$step}: {$line}"),
          step: step_name(step),
          line: line |> line_value(:message) |> received_text()
        )

      meta = line |> line_meta() |> Map.merge(at(step_run)) |> Map.put("level", level)

      line
      |> line_kind(level)
      |> line(message, step_run, meta, line_key(line, index, step_run))
      |> happened(line)
    end)
  end

  defp log_lines(_step, _step_run, _lines), do: []

  # A model's answer keeps its own time; any other line is told as it is written.
  defp happened({kind, opts}, %{at: %DateTime{} = at}), do: {kind, Keyword.put(opts, :at, at)}
  defp happened(line, _now), do: line

  defp line_key(line, index, step_run) do
    case line_value(line, :key) do
      "" -> once("log_#{index}", step_run)
      key -> "line:" <> key
    end
  end

  defp line_kind(line, level) do
    kind = line_value(line, :kind)

    case Regex.match?(~r/^(model_[a-z0-9_]{1,70}|check_(info|warn))$/, kind) do
      true -> kind
      false -> "log_" <> level
    end
  end

  defp line_meta(%{meta: %{} = meta}), do: Value.string_keys(meta)
  defp line_meta(%{"meta" => %{} = meta}), do: meta
  defp line_meta(_line), do: %{}

  defp line_value(line, key) when is_map(line),
    do: to_string(Map.get(line, key, Map.get(line, Atom.to_string(key))) || "")

  defp level(level) when level in @levels, do: level
  defp level(_level), do: "info"

  @typedoc "How a step's tool call ended: how, after how many `ms`, `why` it did not go well, and the `key` that keeps its line once."
  @type tool_call :: %{
          required(:outcome) => :ok | :refused | :failed,
          required(:ms) => non_neg_integer(),
          required(:key) => String.t(),
          optional(:why) => String.t() | nil
        }

  @doc """
  The line of a call of `tool` (a `MishkaAutomation.Tools` entry or a tool of the hub) that a step has just
  made, from its `context`: written as the call ends, so a running step's log grows with it. Its kind says
  how it went: `tool_called`, `tool_slow` (`MishkaAutomation.Run.SiteLines.slow_ms/0` or longer),
  `tool_refused` or `tool_failed`. What the tool was given and what it answered are never in it. One
  insert; nothing for a call of no step run, as an item of a for each's chunk makes.
  """
  @spec tool_called(map(), map(), tool_call()) :: :ok
  def tool_called(%{run_id: run_id, step_run_id: id} = context, tool, call)
      when is_binary(run_id) and is_binary(id) do
    run = %{id: run_id, site_id: context.site_id, trial_of_id: context[:trial]}
    server = tool.source || gettext("this site")
    kind = tool_kind(call)

    meta = %{
      "tool" => tool.name,
      "server" => server,
      "server_id" => tool.server_id,
      "ms" => call.ms
    }

    write(
      run,
      kind,
      tool_said(kind, tool.name, server, call),
      %{id: id},
      meta,
      "tool:" <> call.key
    )
  end

  def tool_called(_no_step_run, _tool, _call), do: :ok

  defp tool_kind(%{outcome: :failed}), do: "tool_failed"
  defp tool_kind(%{outcome: :refused}), do: "tool_refused"

  defp tool_kind(%{ms: ms}),
    do: if(ms >= SiteLines.slow_ms(), do: "tool_slow", else: "tool_called")

  defp tool_said("tool_called", name, server, %{ms: ms}),
    do:
      plain("default", gettext_noop("{$tool} answered in {$ms} ms through {$server}"),
        tool: name,
        ms: to_string(ms),
        server: server
      )

  defp tool_said("tool_slow", name, server, %{ms: ms}),
    do:
      plain("default", gettext_noop("{$tool} was slow: {$seconds} s through {$server}"),
        tool: name,
        seconds: SiteLines.seconds(ms),
        server: server
      )

  defp tool_said("tool_refused", name, _server, call),
    do:
      plain("default", gettext_noop("{$tool} was refused: {$why}"),
        tool: name,
        why: said_why(call)
      )

  defp tool_said("tool_failed", name, _server, call),
    do: plain("default", gettext_noop("{$tool} failed: {$why}"), tool: name, why: said_why(call))

  defp said_why(%{why: why}) when is_binary(why) and why != "", do: received_text(why)
  defp said_why(_call), do: gettext("it did not say why")

  @typedoc """
  How a person's step woke: `{:answered, outcome, {id, name}}` after a person's answer to its own card
  (`name` nil when it is not known), so the line is that person's act, `{:answered, outcome}` after the
  answer to another card, which has a line of its own, `{:expired, then}`
  when nobody answered its card in time (`then`, what followed, or nil). `{:held, round}` for a
  step its checks kept (`MishkaAutomation.Engine.StepChecks`): it is asked to fix what they found in
  that round, or a person decides (nil). nil for any other step.
  """
  @type answer ::
          {:answered, String.t()}
          | {:answered, String.t(), {String.t(), String.t() | nil}}
          | {:expired, String.t() | nil}
          | {:held, pos_integer() | nil}
          | nil

  @doc """
  A step answered `outcome`; `recorded?` when the sandbox only wrote down what it would do; a
  person's step says its `answer` instead of "done". The lines the step answered under `log:`
  (`log`, see `step_log/4`) come first, in the same insert.
  """
  @spec step_done(
          map(),
          map(),
          map(),
          String.t(),
          boolean(),
          integer() | nil,
          answer(),
          [map()]
        ) :: :ok
  def step_done(run, step, step_run, outcome, recorded?, ran_ms, answer \\ nil, log \\ []) do
    short? = not recorded? and is_nil(answer) and StepType.fell_short?(step["type"], outcome)

    message =
      case {recorded?, step_run.output} do
        {true, %{"stand_in" => true}} ->
          plain("default", gettext_noop("{$step}: answered by its stand-in: {$outcome}"),
            step: step_name(step),
            outcome: outcome
          )

        {true, %{"answered_by" => "sandbox"}} ->
          plain("default", gettext_noop("{$step}: answered by the sandbox: {$outcome}"),
            step: step_name(step),
            outcome: outcome
          )

        {true, _output} ->
          plain("default", gettext_noop("{$step}: recorded, not done"), step: step_name(step))

        {false, _output} when short? ->
          plain("default", gettext_noop("{$step}: ended: {$outcome}"),
            step: step_name(step),
            outcome: PipeKind.name(outcome)
          )

        {false, _output} ->
          done_sentence(step, answer)
      end

    meta =
      step_run
      |> at()
      |> Map.merge(%{"outcome" => outcome, "real" => not recorded?, "ms" => ran_ms})
      |> Map.merge(warned(short?, answer))
      |> Map.merge(if recorded?, do: %{}, else: answered_by(answer))

    done = line("step_done", message, step_run, meta, once("step_done", step_run))
    write_lines(run, log_lines(step, step_run, log) ++ [done])
  end

  defp warned(true, _answer), do: %{"warned" => true}
  defp warned(_short?, {:held, _round}), do: %{"warned" => true}
  defp warned(_short?, _answer), do: %{}

  defp done_sentence(step, {:held, nil}),
    do:
      plain("default", gettext_noop("{$step}: held by its checks, a person decides"),
        step: step_name(step)
      )

  defp done_sentence(step, {:held, round}),
    do:
      plain(
        "default",
        gettext_noop("{$step}: held by its checks, it is asked to fix this, fix round {$round}"),
        step: step_name(step),
        round: round
      )

  defp done_sentence(step, {:expired, then}) when is_binary(then),
    do:
      plain("default", gettext_noop("{$step}: the card ended with no answer. {$then}."),
        step: step_name(step),
        then: trim(then)
      )

  defp done_sentence(step, {:expired, nil}),
    do:
      plain("default", gettext_noop("{$step}: the card ended with no answer"),
        step: step_name(step)
      )

  defp done_sentence(step, {:answered, outcome, {_id, who}})
       when outcome in ["approved", "rejected", "answered", "changes", "again", "carry_on"],
       do:
         plain(
           "default",
           case outcome do
             "approved" -> gettext_noop("{$step}: {$who} approved")
             "rejected" -> gettext_noop("{$step}: {$who} rejected")
             "answered" -> gettext_noop("{$step}: {$who} answered")
             "changes" -> gettext_noop("{$step}: {$who} asked for changes")
             "again" -> gettext_noop("{$step}: {$who} had it tried again")
             "carry_on" -> gettext_noop("{$step}: {$who} let the run carry on")
           end,
           step: step_name(step),
           who: person(who)
         )

  defp done_sentence(step, {:answered, "approved"}),
    do: plain("default", gettext_noop("{$step}: approved"), step: step_name(step))

  defp done_sentence(step, {:answered, "rejected"}),
    do: plain("default", gettext_noop("{$step}: rejected"), step: step_name(step))

  defp done_sentence(step, {:answered, "answered"}),
    do: plain("default", gettext_noop("{$step}: answered"), step: step_name(step))

  defp done_sentence(step, {:answered, "changes"}),
    do: plain("default", gettext_noop("{$step}: changes asked"), step: step_name(step))

  defp done_sentence(step, _answer),
    do: plain("default", gettext_noop("{$step}: done"), step: step_name(step))

  @doc "A step failed and its next attempt starts after `seconds`."
  @spec step_retried(map(), map(), map(), String.t(), non_neg_integer()) :: :ok
  def step_retried(run, step, step_run, error, seconds) do
    message =
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{{$step} failed: {$error}. Try {$try} starts in {$count} second.}}\n* {{{$step} failed: {$error}. Try {$try} starts in {$count} seconds.}}"
        ),
        step: step_name(step),
        error: trim(error),
        try: step_run.attempt + 1,
        count: seconds
      )

    write(run, "step_retried", message, step_run, at(step_run), once("step_retried", step_run))
  end

  @doc "A step failed for good: the cursor follows its error path, or the run ends."
  @spec step_failed(map(), map(), map(), String.t()) :: :ok
  def step_failed(run, step, step_run, error) do
    message =
      plain("default", gettext_noop("{$step} failed: {$error}"),
        step: step_name(step),
        error: error
      )

    write(run, "step_failed", message, step_run, at(step_run), once("step_failed", step_run))
  end

  @doc """
  What a step brought back after its run was stopped, or its group ended without it: it is kept on
  the step run, and nothing followed.
  """
  @spec step_late(map(), map(), map()) :: :ok
  def step_late(run, step, step_run) do
    message =
      plain(
        "default",
        gettext_noop("{$step}: ended after the run had stopped it. Nothing followed."),
        step: step_name(step)
      )

    write(run, "step_late", message, step_run, at(step_run), once("step_late", step_run))
  end

  @doc "What held a step has room again, or is there again, so its step goes on."
  @spec went_on(map(), map(), map()) :: :ok
  def went_on(run, step, step_run) do
    message = plain("default", gettext_noop("{$step}: goes on"), step: step_name(step))
    write(run, "step_started", message, step_run, at(step_run), once("step_went_on", step_run))
  end

  @doc """
  A step waits on `wait` (`MishkaAutomation.Wait`): for its time, for a person's answer, or
  (`:subflow`) for the run it started. A step may wait more than once in one step run (the level's
  gate, then each turn's card of an agent), so the line is one of its wait, not of its step run.
  For room in a budget (`:budget`) it is given the sentence that says what holds it, and a step
  held again and again says it once. For something its step cannot run without (`:needs`,
  `MishkaAutomation.Engine.Needs`) it is given what is missing, and for
  something outside the run (`:outside`, `MishkaAutomation.Engine.Outside`) whom it waits for.
  """
  @spec waiting(
          map(),
          map(),
          map(),
          :timer | :decision | :subflow | :budget | {:needs | :outside, String.t()},
          map() | String.t()
        ) :: :ok
  def waiting(run, step, step_run, :decision, wait) do
    message =
      plain("default", gettext_noop("{$step}: a card was sent. The run is parked."),
        step: step_name(step)
      )

    meta = Map.merge(at(step_run), %{"until" => wait.until, "wait_id" => wait.id})
    write(run, "wait_opened", message, step_run, meta, "wait_opened:#{wait.id}")
  end

  def waiting(run, step, step_run, :subflow, wait) do
    message =
      plain(
        "default",
        gettext_noop("{$step}: started another workflow's run and waits for it to end"),
        step: step_name(step)
      )

    meta = Map.put(at(step_run), "child_run_id", wait.child_run_id)
    write(run, "step_waiting", message, step_run, meta, "step_waiting:#{wait.id}")
  end

  def waiting(run, step, step_run, :budget, said) do
    message =
      plain("default", gettext_noop("{$step}: {$held} The run keeps its place."),
        step: step_name(step),
        held: said
      )

    write(run, "step_waiting", message, step_run, at(step_run), once("step_waiting", step_run))
  end

  def waiting(run, step, step_run, {:needs, what}, wait) do
    message =
      plain(
        "default",
        gettext_noop(
          "{$step} waits: {$what}. The run keeps its place, and no step before it runs again."
        ),
        step: step_name(step),
        what: what
      )

    meta = Map.put(at(step_run), "until", wait.until)
    write(run, "step_waiting", message, step_run, meta, "step_waiting:#{wait.id}")
  end

  def waiting(run, step, step_run, {:outside, who}, wait) do
    message =
      plain("default", gettext_noop("{$step} waits for {$who}. The run keeps its place."),
        step: step_name(step),
        who: who
      )

    meta = Map.put(at(step_run), "until", wait.until)
    write(run, "step_waiting", message, step_run, meta, "step_waiting:#{wait.id}")
  end

  def waiting(run, step, step_run, :timer, wait) do
    message =
      plain("default", gettext_noop("{$step}: waits until {$time}"),
        step: step_name(step),
        time: SiteClock.text(wait.until, "%H:%M:%S", run)
      )

    meta = Map.put(at(step_run), "until", wait.until)
    write(run, "step_waiting", message, step_run, meta, "step_waiting:#{wait.id}")
  end

  @doc """
  A step goes on after the card `wait` was answered by `who` (their name, nil when it is not known),
  or ended with no answer: a card that is not a person's step's own, whose "done" line says it.
  """
  @spec card_answered(map(), map(), map(), map(), String.t() | nil) :: :ok
  def card_answered(run, step, step_run, wait, who) do
    message = answered_sentence(wait, step_name(step), person(who))

    meta =
      step_run
      |> at()
      |> Map.put("wait_id", wait.id)
      |> Map.merge(answered_by({:answered, nil, {wait.answered_by_id, who}}))

    write(run, "card_answered", message, step_run, meta, "card_answered:#{wait.id}")
  end

  defp person(nil), do: plain("default", gettext_noop("A person"), [])
  defp person(name), do: name

  # Whose act a line is, for "Done by" and for the links of the line.
  defp answered_by({:answered, _outcome, {id, who}}) do
    who = person(who)
    Map.merge(%{"answered_by" => id, "person" => who}, unnamed(who, People.a_master()))
  end

  defp answered_by(_by_nobody), do: %{}

  # The words that stand for a master, which `MishkaAutomation.People.named_lines/2` reads.
  defp unnamed(who, who), do: %{"unnamed" => who}
  defp unnamed(_named, _a_master), do: %{}

  defp answered_sentence(%{state: :expired}, step, _who),
    do: plain("default", gettext_noop("{$step}: nobody answered the card in time"), step: step)

  defp answered_sentence(
         %{state: :cancelled, decision: %{"gone" => %{"server" => server}}},
         step,
         _who
       ),
       do:
         plain(
           "default",
           gettext_noop(
             "{$step}: the card ended, the server \"{$server}\" of its tools was removed"
           ),
           step: step,
           server: server
         )

  defp answered_sentence(
         %{answer: %{"answer" => "approved", "vouch" => true}, decision: %{"may_vouch" => true}},
         step,
         who
       ),
       do:
         plain(
           "default",
           gettext_noop("{$step}: {$who} read the words from outside and let the run go on"),
           step: step,
           who: who
         )

  defp answered_sentence(%{answer: %{"answer" => "approved"}}, step, who),
    do: plain("default", gettext_noop("{$step}: {$who} approved the card"), step: step, who: who)

  defp answered_sentence(%{answer: %{"note" => "" <> note}}, step, who) when note != "",
    do:
      plain("default", gettext_noop("{$step}: {$who} rejected the card: {$note}"),
        step: step,
        who: who,
        note: note
      )

  defp answered_sentence(_wait, step, who),
    do: plain("default", gettext_noop("{$step}: {$who} rejected the card"), step: step, who: who)

  @doc "A group opened `total` branches at its gate."
  @spec gate_opened(map(), map(), map()) :: :ok
  def gate_opened(run, step, gate) do
    message =
      plain("default", gettext_noop("{$step}: {$total} branches started"),
        step: step_name(step),
        total: gate.branches_total
      )

    meta = %{"total" => gate.branches_total}
    write(run, "gate_opened", message, gate, meta, once("gate_opened", gate))
  end

  @doc "The run's cursor joined a group whose gate closed."
  @spec gate_closed(map(), map(), map(), map()) :: :ok
  def gate_closed(run, step, join_step_run, gate) do
    message = gate_sentence(step, gate)

    meta = %{
      "ok" => gate.branches_ok,
      "refused" => gate.branches_refused,
      "failed" => gate.branches_failed,
      "total" => gate.branches_total,
      "closed_as" => to_string(gate.closed_as)
    }

    write(run, "gate_closed", message, join_step_run, meta, once("gate_closed", join_step_run))
  end

  defp gate_sentence(step, %{branches_refused: refused} = gate) when refused > 0,
    do:
      plain(
        "default",
        gettext_noop("{$step}: {$approved} of {$total} branches approved, {$refused} refused"),
        step: step_name(step),
        approved: gate.branches_ok - refused,
        refused: refused,
        total: gate.branches_total
      )

  defp gate_sentence(step, gate),
    do:
      plain("default", gettext_noop("{$step}: {$ok} of {$total} branches ended well"),
        step: step_name(step),
        ok: gate.branches_ok,
        total: gate.branches_total
      )

  @doc "A step of a for-each's chunk ran over its `count` items, `failed` of them failed."
  @spec chunk_step(map(), map(), map(), non_neg_integer(), non_neg_integer()) :: :ok
  def chunk_step(run, step, branch, count, failed) do
    message =
      plain(
        "default",
        gettext_noop("{$step}: {$count} items of chunk {$chunk}, {$failed} failed"),
        step: step_name(step),
        count: count,
        chunk: branch.key,
        failed: failed
      )

    meta = %{
      "step_id" => step["id"],
      "branch_id" => branch.id,
      "items" => count,
      "failed" => failed
    }

    write(run, "chunk_step", message, nil, meta, "chunk_step:#{branch.id}:#{step["id"]}")
  end

  @doc "A person sent the run back to `step`, with what they said about it (`note`, or nil)."
  @spec run_resumed(map(), map(), pos_integer(), String.t() | nil) :: :ok
  def run_resumed(run, step, round, note) do
    message = sent_back(step_name(step), words(note))

    meta =
      Map.reject(
        %{"step_id" => step["id"], "round" => round, "note" => words(note)},
        &is_nil(elem(&1, 1))
      )

    write(run, "run_resumed", message, nil, meta, "run_resumed:#{round}")
  end

  defp sent_back(step, nil),
    do: plain("default", gettext_noop("Sent back to {$step}"), step: step)

  defp sent_back(step, note),
    do: plain("default", gettext_noop("Sent back to {$step}: {$note}"), step: step, note: note)

  defp words(note) when note in [nil, ""], do: nil
  defp words(note), do: String.slice(note, 0, 500)

  @doc "A new run begins at `step` (\"Run again from this step\"): no round, no person's send-back."
  @spec run_restarted(map(), map()) :: :ok
  def run_restarted(run, step) do
    message = plain("default", gettext_noop("Started again from {$step}"), step: step_name(step))
    write(run, "run_restarted", message, nil, %{"step_id" => step["id"]}, "run_restarted")
  end

  @doc "The server stopped while `step` worked (nil between two steps), and the run goes on; once for each `key`."
  @spec server_stopped(map(), map() | nil, map() | nil, String.t()) :: :ok
  def server_stopped(run, nil, step_run, key) do
    message =
      plain("default", gettext_noop("The server stopped. The run goes on from there."), [])

    write(run, "server_stopped", message, step_run, %{}, key)
  end

  def server_stopped(run, step, step_run, key) do
    message =
      plain(
        "default",
        gettext_noop("The server stopped while \"{$step}\" worked. The run goes on from there."),
        step: step_name(step)
      )

    write(run, "server_stopped", message, step_run, %{"step_id" => step["id"]}, key)
  end

  @doc "The run ended: well (`nil`; `warned?`, with a warning), or with a sentence."
  @spec run_ended(map(), String.t() | nil, boolean()) :: :ok
  def run_ended(run, error, warned? \\ false)

  def run_ended(run, nil, warned?),
    do: write(run, "run_finished", finished(warned?), nil, %{"warned" => warned?}, "run_ended")

  def run_ended(run, error, _warned?),
    do:
      write(
        run,
        "run_failed",
        plain("default", gettext_noop("{$reason}. The run stopped."), reason: trim(error)),
        nil,
        %{},
        "run_ended"
      )

  defp finished(true), do: gettext("Run finished with a warning")
  defp finished(false), do: gettext("Run finished well")

  @doc """
  A card nobody answered in time went to `person` (`rule`: `"next"` or `"owner"`) with a new end
  time, instead of stopping the run.
  """
  @spec card_passed(map(), map(), String.t()) :: :ok
  def card_passed(wait, person, rule) do
    who = People.kept(person)

    message =
      plain(
        "default",
        gettext_noop("Nobody answered \"{$card}\" in time: it went to {$who}, until {$time}"),
        card: wait.title || wait.step_id,
        who: who,
        time: SiteClock.text(wait.until, "%Y-%m-%d %H:%M", wait)
      )

    meta = %{
      "wait_id" => wait.id,
      "step_id" => wait.step_id,
      "to_id" => person.id,
      "person" => who,
      "rule" => rule,
      "until" => wait.until
    }

    meta = Map.merge(meta, unnamed(who, People.a_master()))

    write(
      %{id: wait.run_id, site_id: wait.site_id},
      "card_passed",
      message,
      nil,
      meta,
      "card_passed:#{wait.id}:#{person.id}"
    )
  end

  @doc """
  `person` marked `finding` as known, with why; of a security check, as the second one who agreed. In
  the journal of the run that met it last, if it is still there.
  """
  @spec finding_known(map(), map() | nil) :: :ok
  def finding_known(%{last_run_id: nil}, _person), do: :ok

  def finding_known(finding, person) do
    who = known_who(person)

    message =
      plain("default", known_words(finding),
        step: finding.step_name || finding.step_id,
        who: who,
        said: String.trim_trailing(finding.said, "."),
        why: finding.known_why
      )

    meta =
      %{
        "step_id" => finding.step_id,
        "finding_id" => finding.id,
        "known_by" => finding.known_by_id
      }
      |> Map.merge(unnamed(who, People.a_master()))

    write(
      %{id: finding.last_run_id, site_id: finding.site_id},
      "check_known",
      message,
      nil,
      meta,
      "check_known:#{finding.id}:#{DateTime.to_unix(finding.known_at, :microsecond)}"
    )
  end

  defp known_who(nil), do: plain("default", gettext_noop("A person"), [])
  defp known_who(person), do: People.kept(person)

  defp known_words(%{security: true}),
    do: gettext_noop("{$step}: {$who} agreed that \"{$said}\" is known: {$why}")

  defp known_words(_finding),
    do: gettext_noop("{$step}: {$who} marked \"{$said}\" as known: {$why}")

  @doc "A person refused a step and nothing follows that answer: the run was stopped, why."
  @spec run_stopped(map(), String.t()) :: :ok
  def run_stopped(run, reason),
    do:
      write(
        run,
        "run_cancelled",
        plain("default", gettext_noop("{$reason}. The run was stopped."), reason: trim(reason)),
        nil,
        %{"by" => "answer"},
        "run_ended"
      )

  @doc "A person stopped the run, with their reason when they gave one."
  @spec run_cancelled(map()) :: :ok
  def run_cancelled(%{error: reason} = run) when is_binary(reason) and reason != "",
    do:
      write(
        run,
        "run_cancelled",
        plain("default", gettext_noop("{$reason}. The run stopped."), reason: trim(reason)),
        nil,
        %{},
        "run_ended"
      )

  def run_cancelled(run),
    do: write(run, "run_cancelled", gettext("A person stopped the run."), nil, %{}, "run_ended")

  @doc """
  `data` as a step run keeps it in `input`: every value under a name that reads like a secret
  (a password, a token, a key, an authorization or cookie header, a signature) becomes
  `"[hidden]"`, at any depth. A whole number under a name that counts a model's tokens
  (`max_tokens`, `tokens_in`) is kept: it is a number of tokens, never one.

  It is the one rule of every place that shows a run's data: a step's input and output, an agent's
  turns, a decision's card, a file of runs and what the hub's tools answer about a run.
  `received_text/1` is the same rule for a text.
  """
  @spec received(term()) :: term()
  def received(data) when is_map(data) and not is_struct(data) do
    Map.new(data, fn
      {name, _value} = pair when is_binary(name) or is_atom(name) -> hide(pair, secret?(pair))
      {name, value} -> {name, received(value)}
    end)
  end

  def received(data) when is_list(data), do: Enum.map(data, &received/1)
  def received(data), do: data

  @doc """
  Whether `data` holds a value `received/1` hides, at any depth, or one it hid (`"[hidden]"`).
  """
  @spec hides?(term()) :: boolean()
  def hides?(data) when is_map(data) and not is_struct(data) do
    Enum.any?(data, fn
      {name, value} = pair when is_binary(name) or is_atom(name) -> secret?(pair) or hides?(value)
      {_name, value} -> hides?(value)
    end)
  end

  def hides?(data) when is_list(data), do: Enum.any?(data, &hides?/1)
  def hides?(data), do: data == "[hidden]"

  defp hide({name, _value}, true), do: {name, "[hidden]"}
  defp hide({name, value}, false), do: {name, received(value)}

  defp secret?({name, value}) do
    name = to_string(name)
    Regex.match?(@secret, name) and not (count?(value) and name in @counts)
  end

  defp count?(value), do: is_integer(value) or value in [nil, ""]

  @doc """
  `text`, such as a line a step logged or a tool's answer cut short, by the rule of `received/1`:
  a text that is JSON has its values hidden as data, and any other text the value after a name
  that reads like a secret (`api_key=…`, `"token": "…"`). The words around it stay.

      Lines.received_text("sent with token=abc")
      #=> "sent with token=[hidden]"
  """
  @spec received_text(String.t()) :: String.t()
  def received_text(text) when is_binary(text) do
    case JSON.decode(text) do
      {:ok, data} when is_map(data) or is_list(data) -> rewritten(text, data, received(data))
      _plain -> Regex.replace(@secret_in_text, text, &hide_in_text/4)
    end
  end

  defp rewritten(text, data, data), do: text
  defp rewritten(_text, _data, hidden), do: JSON.encode!(hidden)

  defp hide_in_text(all, name, between, value) do
    case name in @counts and value =~ ~r/^\d+$/ do
      true -> all
      false -> name <> between <> "[hidden]"
    end
  end

  # A line of one moment (a step run's start, the run's end) carries a key, so a job that runs
  # again writes it once.
  defp once(kind, %{execution_id: execution_id}), do: "#{kind}:#{execution_id}"

  defp write(run, kind, message, step_run, meta, key),
    do: write_lines(run, [line(kind, message, step_run, meta, key)])

  defp line(kind, message, step_run, meta, key),
    do: {kind, [message: cut(message), step_run: step_run, meta: meta, key: key]}

  defp write_lines(run, lines) do
    case Journal.write_many(run, lines) do
      {:ok, _lines} ->
        :ok

      {:error, error} ->
        kinds = Enum.map_join(lines, ", ", &elem(&1, 0))
        not_written("#{kinds} lines of run #{run.id}", error)
    end
  end

  @doc """
  Says in the server's log that `lines` could not be written: the journal tells, it never decides.
  Only the kinds of `error` are said (`MishkaAutomation.Hub.Error.Raised.kinds/1`): a row that
  could not be written holds what somebody sent.
  """
  @spec not_written(String.t(), term()) :: :ok
  def not_written(lines, error),
    do: Logger.warning("Automation could not write the #{lines}: #{Raised.kinds(error)}")

  defp at(%{attempt: attempt, visit: visit}), do: %{"attempt" => attempt, "visit" => visit}

  defp trim(text), do: text |> String.trim() |> String.trim_trailing(".")

  defp cut(message) when byte_size(message) <= @max, do: message
  defp cut(message), do: String.slice(message, 0, @max) <> "…"

  # Who started it, and what the line keeps of a master. The person is read without a site: a master
  # belongs to none, and every reader of the run reads the line, so it says "A master".
  defp started_by(%{started_by_kind: :person, started_by_id: id}) when is_binary(id) do
    case People.by_id([id], nil) do
      %{^id => %{name: name}} ->
        meta = name |> unnamed(People.a_master()) |> kept_id("started_by", id)
        {plain("default", gettext_noop("{$who}, by hand"), who: name), meta}

      _gone ->
        {gettext("someone, by hand"), %{}}
    end
  end

  defp started_by(run) do
    case Ash.load(run, :started_by_text, authorize?: false, tenant: run.site_id) do
      {:ok, %{started_by_text: text}} when is_binary(text) -> {text, %{}}
      _unknown -> {gettext("a trigger"), %{}}
    end
  end

  defp kept_id(meta, _key, _id) when meta == %{}, do: meta
  defp kept_id(meta, key, id), do: Map.put(meta, key, id)
end
