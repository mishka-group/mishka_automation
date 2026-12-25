# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.Trace do
  @moduledoc """
  One run as a trace on the Control room: its steps as spans on one timeline, from the moment the
  run was made to its end (or now, while it goes), worked out from
  `MishkaAutomationWeb.Control.Page.trace/2` with no query of its own.

    * The time before its first step, when it waited for a free place (held by its workflow's or
      its site's runs at once) or for the engine, is its own span, "Waited its turn".
    * Each step of the lane (`MishkaAutomationWeb.Run.Page.lane/1`) is a span from its first try
      to its last try's end, in its state's colour (a warning's when it ended but did not go well,
      as "Ended: no tools", `MishkaAutomationWeb.Run.Page.fell_short/1`), with what it did under it: each try when it
      was tried more than once, each card it asked a person and each timer it waited on (a delay,
      or the pause before a retry), each call of a connection it made, each model call, tool call and
      coding agent's session its log has a line of (`MishkaAutomation.Engine.Lines`), and each of its checks
      (`MishkaAutomation.StepCheck`). A row opens the page of what it names: the card, the connection, the
      model's provider, the tool, the agent's task, and Checks and learning.
    * The stats say when it started, how long it took (the steps' own run time, as One run's page
      says it; while it goes, the time so far of about its workflow's usual time), its steps and
      calls, its tokens and cost (`MishkaAutomation.Spend.Page.run/3`, read with the run), its
      project and its level. A step's tries are said
      in its row.

  Times are said in the run's site's time zone (`MishkaAutomation.Run.List.zone/1`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Engine.{Errors, Needs, StepChecks}
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Run.Log
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.Overview.Parts, as: OverviewParts
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Run.Page, as: RunPage

  @doc """
  The trace of `read` (`Control.Page.trace/2`) at `now`: `%{id:, run_id:, title:, state:,
  sandbox?:, stats:, ticks:, rows:, now:}`, `sandbox?` true for a sandbox run. A row is `%{name:, kind:, icon:, state:, left:, width:, note:, href:,
  child?:}`, `left` and `width` in percent of the timeline; `now` is where the timeline's end is
  while the run goes (nil once it ended).
  """
  @spec build(map(), DateTime.t()) :: map()
  def build(%{run: run, lane: lane} = read, now \\ DateTime.utc_now()) do
    start = run.inserted_at
    ended = run.finished_at
    finish = ended || now
    total = max(DateTime.diff(finish, start, :millisecond), 1000)
    zone = RunList.zone(run.site_id)
    held = held_ms(run, first_start(lane), finish)
    span = fn from, to -> bar(start, total, from, to) end

    rows =
      held_rows(run, held, span) ++
        Enum.flat_map(lane, &step_rows(&1, read, finish, span))

    %{
      id: Log.trace_id(run.id),
      run_id: run.id,
      title:
        gettext("Run \#{$number} · {$name}",
          number: MishkaAutomationWeb.Overview.Parts.number(run.number),
          name: name(run)
        ),
      state: state(run),
      sandbox?: run.sandbox == true,
      stats: stats(run, calls(read), Map.get(read, :spent), zone, finish),
      ticks: for(part <- [0, 0.25, 0.5, 0.75, 1], do: RunPage.ms(round(total * part))),
      rows: rows,
      now: if(is_nil(ended), do: 100.0)
    }
  end

  # A connection's call, a model's and a tool's, as the design counts them.
  defp calls(%{calls: calls, lines: lines}),
    do: length(calls) + Enum.count(lines, &(Log.source_of(&1.kind) in [:model, :tool]))

  defp name(%{workflow: %{name: name}}) when is_binary(name), do: name
  defp name(_run), do: gettext("A workflow")

  @doc "The state a trace's pill says: `:ok`, `:run`, `:wait`, `:held`, `:needs`, `:warned`, `:fail`, `:stopped` or `:skipped`."
  @spec state(map()) :: atom()
  def state(%{shown_state: :held}), do: :held
  def state(%{shown_state: :needs}), do: :needs
  def state(%{shown_state: shown}) when shown in [:run, :timer, :budget], do: :run
  def state(%{shown_state: :wait}), do: :wait
  def state(%{shown_state: :fail}), do: :fail
  def state(%{shown_state: :stopped}), do: :stopped
  def state(%{shown_state: :skipped}), do: :skipped
  def state(%{shown_state: :warned}), do: :warned
  def state(_run), do: :ok

  defp first_start(lane) do
    lane
    |> Enum.flat_map(& &1.attempts)
    |> Enum.map(& &1.inserted_at)
    |> Enum.min(DateTime, fn -> nil end)
  end

  defp held_ms(run, %DateTime{} = first, _finish),
    do: max(DateTime.diff(first, run.inserted_at, :millisecond), 0)

  defp held_ms(%{state: state} = run, nil, finish) when state in [:held, :queued],
    do: max(DateTime.diff(finish, run.inserted_at, :millisecond), 0)

  defp held_ms(_run, nil, _finish), do: 0

  defp held_rows(%{state: state} = run, held, span) when held >= 1000 or state == :held do
    [
      Map.merge(span.(run.inserted_at, DateTime.add(run.inserted_at, held, :millisecond)), %{
        name: held_name(run),
        kind: :held,
        icon: "clock",
        state: if(state in [:held, :queued], do: :wait, else: :held),
        note: gettext("waited {$time}", time: RunPage.ms(held)),
        href: RunPage.path(run.id, %{}),
        child?: false
      })
    ]
  end

  defp held_rows(_run, _held, _span), do: []

  defp held_name(%{state: :held, held_for: :site}),
    do: gettext("Held: the site's runs at once are full")

  defp held_name(%{state: :held, held_for: :per_minute}),
    do: gettext("Held: its workflow's starts a minute are used up")

  defp held_name(%{state: :held, held_for: :needs} = run), do: held_need(run)

  defp held_name(%{state: :held}), do: gettext("Held: its workflow's runs at once are full")
  defp held_name(_run), do: gettext("Waited its turn")

  defp held_need(%{needs_text: what}) when is_binary(what),
    do: gettext("Held: {$what}", what: what)

  defp held_need(_run), do: gettext("Held: something it needs is off")

  ## A step and what it did

  defp step_rows(step, %{run: run} = read, finish, span) do
    tries = step.attempts
    from = tries |> Enum.map(& &1.inserted_at) |> Enum.min(DateTime, fn -> nil end)
    last = List.last(tries) || step.step_run
    to = step_end(step.state, last, finish)
    short = RunPage.fell_short(step.step_run)

    bar =
      case from do
        nil -> %{left: 100.0, width: 0.0}
        from -> span.(from, to || from)
      end

    row =
      Map.merge(bar, %{
        name: "#{step.number}. #{step.name}",
        kind: step.kind,
        icon: step.icon,
        state: if(short, do: :warned, else: step_state(step.state)),
        note: tries_note(ended_note(short, step_note(step, last)), length(tries)),
        href: RunPage.path(run.id, %{"step" => step.id}),
        child?: false
      })

    kids =
      (try_rows(step, tries, finish, span) ++
         wait_rows(step, read.waits, finish, span) ++
         call_rows(step, read.calls, span) ++
         line_rows(step, read.lines, run, span) ++ check_rows(step, read.checks, run, span))
      |> Enum.sort_by(& &1.left)

    [row | kids]
  end

  # A step that still runs or waits ends at the timeline's end, even when its try closed as it
  # parked (a wait for a person or for its time), so its bar reaches the run's now.
  defp step_end(state, _last, finish) when state in [:run, :wait], do: finish
  defp step_end(_state, %{finished_at: %DateTime{} = at}, _finish), do: at
  defp step_end(_state, _last, _finish), do: nil

  defp ended_note(nil, note), do: note
  defp ended_note(short, note), do: gettext("{$ended} · {$note}", ended: short, note: note)

  defp tries_note(note, tries) when tries > 1,
    do: gettext("{$note} · {$count} tries", note: note, count: tries)

  defp tries_note(note, _tries), do: note

  defp step_state(:done), do: :done
  defp step_state(:kept), do: :kept
  defp step_state(:run), do: :run
  defp step_state(:wait), do: :wait
  defp step_state(:fail), do: :fail
  defp step_state(:stopped), do: :stopped
  defp step_state(:skipped), do: :skip
  defp step_state(_todo), do: :todo

  defp step_note(%{state: :done}, last), do: RunPage.took(last) || gettext("done")
  defp step_note(%{state: :kept}, _last), do: gettext("kept from before")
  defp step_note(%{state: :run}, _last), do: gettext("running")
  defp step_note(%{state: :wait, meta: meta}, _last), do: meta || gettext("waits")

  defp step_note(%{state: :fail}, last) do
    case RunPage.took(last) do
      nil -> gettext("failed")
      took -> gettext("failed after {$time}", time: took)
    end
  end

  defp step_note(%{state: :stopped}, _last), do: gettext("stopped")
  defp step_note(%{state: :skipped}, _last), do: gettext("skipped")
  defp step_note(_step, _last), do: gettext("not reached")

  defp try_rows(_step, [], _finish, _span), do: []
  defp try_rows(_step, [_one], _finish, _span), do: []

  defp try_rows(_step, tries, finish, span) do
    for attempt <- tries do
      to = attempt.finished_at || if(attempt.state in [:running, :waiting], do: finish)

      Map.merge(span.(attempt.inserted_at, to || attempt.inserted_at), %{
        name: gettext("Try {$try}", try: attempt.attempt),
        kind: :try,
        icon: "refresh",
        state: if(RunPage.fell_short(attempt), do: :warned, else: try_state(attempt.state)),
        note: attempt |> RunPage.fell_short() |> ended_note(try_note(attempt)),
        href: nil,
        child?: true
      })
    end
  end

  defp try_state(:succeeded), do: :done
  defp try_state(:failed), do: :fail
  defp try_state(:running), do: :run
  defp try_state(:waiting), do: :wait
  defp try_state(_other), do: :todo

  defp try_note(%{state: :failed, error: error}) when is_binary(error),
    do: Errors.readable(error)

  defp try_note(%{state: :failed}), do: gettext("failed")
  defp try_note(%{state: :succeeded} = attempt), do: RunPage.took(attempt) || gettext("done")
  defp try_note(%{state: :running}), do: gettext("running")
  defp try_note(_attempt), do: gettext("waiting")

  defp wait_rows(step, waits, finish, span) do
    for wait <- waits, wait.step_id == step.id do
      to = wait.answered_at || if(wait.state == :open, do: finish, else: wait.until)

      Map.merge(span.(wait.inserted_at, to || wait.inserted_at), %{
        name: wait_name(wait),
        kind: wait_kind(wait),
        icon: wait_icon(wait),
        state: if(wait.state == :open, do: :wait, else: :held),
        note: wait_note(wait, to),
        href: wait_href(wait),
        child?: true
      })
    end
  end

  defp wait_kind(%{kind: :decision}), do: :human
  defp wait_kind(%{kind: :subflow}), do: :tool
  defp wait_kind(_timer), do: :timer

  defp wait_icon(%{kind: :decision}), do: "user"
  defp wait_icon(%{kind: :subflow}), do: "play"
  defp wait_icon(_timer), do: "clock"

  defp wait_href(%{kind: :decision} = wait),
    do: Routes.decisions_path(wait.id)

  defp wait_href(%{kind: :subflow, child_run_id: id}) when is_binary(id),
    do: Routes.run_path(id)

  defp wait_href(_wait), do: nil

  defp wait_name(%{kind: :decision, decision: %{"title" => title}})
       when is_binary(title) and title != "",
       do: title

  defp wait_name(%{kind: :decision}), do: gettext("A person decides")
  defp wait_name(%{kind: :subflow}), do: gettext("The other workflow's run")
  defp wait_name(%{purpose: :budget}), do: gettext("A budget's hold")

  defp wait_name(%{purpose: :needs, state: :open} = wait),
    do:
      gettext("Waits: {$what}",
        what: wait.needs |> Needs.missing(wait.site_id) |> back_or_short()
      )

  defp wait_name(%{purpose: :needs}), do: gettext("Waited for something that was off")

  defp wait_name(%{purpose: :outside, outside_for: who}),
    do: gettext("Waits for {$who}", who: who)

  defp wait_name(%{purpose: :retry}), do: gettext("The pause before the next try")
  defp wait_name(_timer), do: gettext("Waits for its time")

  defp wait_note(%{state: :open, kind: :decision}, _to), do: gettext("waiting for a person")
  defp wait_note(%{state: :open, kind: :subflow}, _to), do: gettext("waiting for it to end")
  defp wait_note(%{state: :open, purpose: :budget}, _to), do: gettext("waiting for room")
  defp wait_note(%{state: :open, purpose: :needs}, _to), do: gettext("waiting until it is back")
  defp wait_note(%{state: :open, purpose: :outside}, _to), do: gettext("waiting for the answer")
  defp wait_note(%{state: :open}, _to), do: gettext("waiting")

  defp wait_note(
         %{state: :answered, kind: :subflow, answer: %{"child" => %{"state" => state}}},
         _to
       ),
       do: gettext("it ended: {$state}", state: state)

  defp wait_note(%{state: :expired, kind: :subflow}, _to),
    do: gettext("it did not end before the time limit")

  defp wait_note(%{state: :expired, purpose: :needs}, _to),
    do: gettext("it was not back in time")

  defp wait_note(%{state: :answered, purpose: purpose} = wait, to)
       when purpose in [:budget, :needs],
       do: gettext("went on after {$time}", time: RunPage.ms(gap(wait.inserted_at, to)))

  defp wait_note(%{state: :answered} = wait, to),
    do: gettext("answered after {$time}", time: RunPage.ms(gap(wait.inserted_at, to)))

  defp wait_note(%{state: :expired}, _to), do: gettext("nobody answered in time")
  defp wait_note(_wait, _to), do: gettext("ended")

  defp back_or_short(missing) when missing == %{}, do: gettext("it is back")
  defp back_or_short(missing), do: Needs.short(missing)

  defp gap(from, %DateTime{} = to), do: max(DateTime.diff(to, from, :millisecond), 0)
  defp gap(_from, _to), do: 0

  defp call_rows(step, calls, span) do
    for call <- calls, call.step_id == step.id do
      ms = call.ms || 0

      Map.merge(span.(DateTime.add(call.at, -ms, :millisecond), call.at), %{
        name: "#{call.method} #{call.path}",
        kind: :tool,
        icon: "plug",
        state: if(call.outcome == :answered, do: :done, else: :fail),
        note: call_note(call),
        href: connection_href(call),
        child?: true
      })
    end
  end

  # The trace knows only the call's connection id: the page's address by id goes to its slug, and
  # names the call's site, as the trace may be read on All sites.
  defp connection_href(%{connection_id: id, site_id: site_id}),
    do: Routes.connection_path(%{slug: id, site_id: site_id}, site: true)

  defp call_note(%{status: status, ms: ms}) when is_integer(status),
    do: "#{status} · #{RunPage.ms(ms || 0)}"

  defp call_note(%{message: message}) when is_binary(message), do: message
  defp call_note(_call), do: gettext("failed")

  ## What its log says it called

  defp line_rows(step, lines, run, span) do
    for %{step_id: id} = line when id == step.id <- lines do
      line.kind
      |> Log.source_of()
      |> line_row(line, run)
      |> Map.merge(ended_at(line.at, line.meta["ms"], span))
      |> Map.merge(%{child?: true, state: line_state(Log.level_of(line.kind))})
    end
  end

  defp ended_at(at, ms, span), do: span.(DateTime.add(at, -(ms || 0), :millisecond), at)

  defp line_row(:model, %{meta: meta}, _run) do
    %{
      name: meta["model"],
      kind: :ai,
      icon: "spark",
      note:
        gettext("{$in :number} in, {$out :number} out, {$cost}",
          in: tokens_in(meta),
          out: meta["tokens_out"] || 0,
          cost: line_cost(meta["cost"])
        ),
      href: meta["provider"] && Routes.provider_path(meta["provider"])
    }
  end

  defp line_row(:tool, %{meta: meta} = line, run) do
    %{
      name: meta["tool"],
      kind: :tool,
      icon: "plug",
      note: tool_note(line.kind, RunPage.ms(meta["ms"] || 0), meta["server"]),
      href: Routes.tool_path(meta["tool"], nil, run.site_id)
    }
  end

  defp line_row(:agent, %{meta: meta} = line, _run) do
    %{
      name: gettext("{$agent} on {$machine}", agent: meta["agent"], machine: meta["machine"]),
      kind: :agent,
      icon: "code",
      note: session_note(line.kind, meta),
      href: Routes.coding_job_path(meta["task_id"])
    }
  end

  @doc "Every token a model read, those from its cache and into it too, as `meta` of its line keeps them."
  @spec tokens_in(map()) :: non_neg_integer()
  def tokens_in(meta),
    do: Enum.sum_by(["tokens_in", "cache_read", "cache_write"], fn name -> meta[name] || 0 end)

  @doc "The cost a line of a model or a coding agent keeps, in dollars, or \"no price\"."
  @spec line_cost(number() | nil) :: String.t()
  def line_cost(nil), do: Words.none()
  def line_cost(cost), do: (cost / 1) |> Decimal.from_float() |> Words.cost(0, 4)

  defp tool_note("tool_failed", _time, _server), do: gettext("failed")
  defp tool_note("tool_refused", _time, _server), do: gettext("refused")

  defp tool_note(_answered, time, server),
    do: gettext("{$time} through {$server}", time: time, server: server)

  defp session_note("agent_failed", _meta), do: gettext("failed")
  defp session_note("agent_stopped", _meta), do: gettext("stopped")

  defp session_note(_finished, meta),
    do:
      gettext(
        ".input {$turns :number}\n.match $turns\none {{1 turn, {$cost}}}\n* {{{$turns} turns, {$cost}}}",
        turns: meta["turns"] || 0,
        cost: line_cost(meta["cost"])
      )

  defp line_state(:error), do: :fail
  defp line_state(:warn), do: :warned
  defp line_state(_well), do: :done

  ## Its checks

  defp check_rows(step, checks, run, span) do
    for %{step_id: id} = check when id == step.id <- checks do
      check.inserted_at
      |> ended_at(check.ms, span)
      |> Map.merge(%{
        name: check.name || StepChecks.label(%{"check" => check.check}),
        kind: :check,
        icon: "shield",
        state: check_state(check),
        note: check_note(check),
        href: Routes.findings_path(run.workflow_id),
        child?: true
      })
    end
  end

  defp check_state(%{status: :pass}), do: :done
  defp check_state(%{status: :skipped}), do: :skip
  defp check_state(%{status: :fail, when_fails: when_fails}) when when_fails != :note, do: :fail
  defp check_state(_open), do: :warned

  defp check_note(%{status: :pass, source: :judge}), do: gettext("the judge says yes")
  defp check_note(%{status: :fail, source: :judge}), do: gettext("the judge says no")
  defp check_note(%{status: :pass}), do: gettext("passed")
  defp check_note(%{status: :skipped}), do: gettext("skipped")
  defp check_note(%{status: :fail}), do: gettext("failed")
  defp check_note(_no_result), do: gettext("no answer")

  defp bar(start, total, from, to) do
    left = DateTime.diff(from, start, :millisecond) / total * 100
    width = DateTime.diff(to, from, :millisecond) / total * 100

    %{left: clamp(left), width: clamp(min(width, 100 - clamp(left)))}
  end

  defp clamp(value), do: value |> max(0.0) |> min(100.0) |> Float.round(2)

  ## The stats

  # A step a group or a pipe compiled to is done too, and is not one of the total.
  defp steps(%{steps_done: done, steps_total: total}) when done > total,
    do: "#{total} of #{total}"

  defp steps(%{steps_done: done, steps_total: total}), do: "#{done} of #{total}"

  # The chips over the timeline, as the design has them: when it started, how long it took (while
  # it goes, "so far of about" the workflow's usual time over its last 20 runs), its steps and
  # calls, its tokens and cost (left out for a reader who may not read usage), its project and its
  # level. Its tries, waits and time held are rows of the timeline.
  defp stats(run, calls, spent, zone, finish) do
    [
      stat(gettext("Started"), clock(run.inserted_at, zone)),
      stat(gettext("Took"), took(run, finish)),
      stat(gettext("Steps"), steps(run)),
      stat(gettext("Calls"), to_string(calls)),
      stat(gettext("Tokens"), spent && OverviewParts.number(spent.tokens)),
      stat(gettext("Cost"), spent && Words.cost(spent.cost, spent.unpriced_calls, 4)),
      stat(gettext("Project"), project(run)),
      stat(gettext("Level"), "L#{run.level_at_start}")
    ]
    |> Enum.reject(&is_nil(&1.value))
  end

  defp stat(key, value), do: %{key: key, value: value}

  defp took(%{finished_at: nil} = run, finish) do
    so_far = RunPage.ms(DateTime.diff(finish, run.inserted_at, :millisecond))

    case usual_ms(run) do
      nil -> gettext("{$time} so far", time: so_far)
      usual -> gettext("{$time} of about {$usual}", time: so_far, usual: RunPage.ms(usual))
    end
  end

  defp took(run, _finish), do: RunPage.took_all(run)

  defp usual_ms(%{workflow: %{recent: %{"usual_ms" => ms}}}) when is_number(ms), do: round(ms)
  defp usual_ms(_run), do: nil

  defp project(%{workflow: %{project: %{name: name}}}) when is_binary(name), do: name
  defp project(_run), do: nil

  @doc "`at` as a clock in `zone`: \"14:22:07\"."
  @spec clock(DateTime.t(), String.t()) :: String.t()
  def clock(at, zone) do
    case DateTime.shift_zone(at, zone) do
      {:ok, local} -> Calendar.strftime(local, "%H:%M:%S")
      {:error, _zone} -> Calendar.strftime(at, "%H:%M:%S")
    end
  end

  @doc "The look of a span's state: the bar's colour and whether it moves."
  @spec look(atom()) :: %{bg: String.t(), border: String.t(), moving?: boolean()}
  def look(:done), do: %{bg: "#1f9d6b", border: "none", moving?: false}
  def look(:kept), do: %{bg: "#a6d9c2", border: "none", moving?: false}
  def look(:run), do: %{bg: "#6d69e6", border: "none", moving?: true}
  def look(:wait), do: %{bg: "#e0a23a", border: "none", moving?: true}
  def look(:warned), do: %{bg: "#e0a23a", border: "none", moving?: false}
  def look(:held), do: %{bg: "#efd6a6", border: "none", moving?: false}
  def look(:fail), do: %{bg: "#c8546d", border: "none", moving?: false}
  def look(:stopped), do: %{bg: "#a8a5a0", border: "none", moving?: false}
  def look(:skip), do: %{bg: "transparent", border: "none", moving?: false}
  def look(_todo), do: %{bg: "transparent", border: "1px dashed #c9c6bd", moving?: false}

  @doc "The tile of a span's kind: `{background, ink}`, the step kinds' colours of the design."
  @spec tile(atom()) :: {String.t(), String.t()}
  def tile(:ai), do: {"#f2f1fc", "#4f4bcc"}
  def tile(:tool), do: {"#eef1fb", "#3d55b8"}
  def tile(:check), do: {"#e9f6ef", "#177a53"}
  def tile(:human), do: {"#fdf3dc", "#8a5a00"}
  def tile(:agent), do: {"#eeedfb", "#4f4bcc"}
  def tile(:held), do: {"#fdf3dc", "#8a5a00"}
  def tile(:timer), do: {"#fdf3dc", "#8a5a00"}
  def tile(_kind), do: {"#f2f1ec", "#5c5a54"}
end
