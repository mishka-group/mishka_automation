# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.Waiting do
  @moduledoc """
  A trigger's start that may not begin yet waits, and is never lost in silence (#343, ADR 0050).

  A workflow's triggers start it at most `per_minute` times a minute. A start over that is a run
  made `held` for its minute (`held_for: :per_minute`), pinned to the version that was live when
  its event came, and begins in the order it came. Two limits hold it, each the site's
  (`MishkaAutomation.Triggers.Defaults`) or the workflow's own under it (`limits/1`):

    * "Starts that may wait" (5,000): while so many of a workflow's triggers' starts wait, for
      their minute or for a free slot, the next event or call is **turned away**: no run and no
      signal is written, it is counted (`MishkaAutomation.StartCount`), and a webhook answers 429
      with the time to try again;
    * "A start waits at most" (24 hours): one that waited so long is cancelled with a sentence and
      counted. Its run stays as long as any run's record, so a person can start it by hand.

  A run a person starts, and one another workflow's step starts, waits for no minute, is never
  turned away, and too old only while it waits for something its steps need.

  A start whose steps surely need something that is missing, such as a tool that is off, waits in the
  same queue (`held_for: :needs`, `MishkaAutomation.Engine.Needs`, #348), within the same two limits.
  Once it is back the starts wait for their minute, and begin in order.

  ## Who lets them begin

  One job a workflow (`:start_waiting`, `queue/2`) runs when the oldest start of the last minute is
  a minute old, lets begin what the minute then allows
  (`MishkaAutomation.Resources.Actions.ReleaseHeld`) and queues itself again while more wait. No
  job exists while nothing waits. The site's sweep, every five minutes, does the same, so a lost job
  only delays them. Both take the site's start lock, so two servers together let begin what one
  would.

  A paused workflow, and one that skips its runs while a connection is refused (ADR 0020), lets
  none begin: its starts wait on, within the same limits, and begin once it is on again
  (`MishkaAutomation.Resources.Changes.LetWaitingBegin`). An archived workflow's end with its other
  runs (`MishkaAutomation.Workflow.Archived`).

  ## Who is told

    * The pages: `MishkaAutomationWeb.Triggers.Words.waiting/1`.
    * The owner, in the bell and by email when the workflow says so: once as a spell of turning
      away begins, once as it ends with its total, and once a day for starts that waited too long.
      Which server tells is decided by a conditional update of the workflow.
    * The Control room: one line for each minute in which calls were turned away.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias Ash.Error.Changes.StaleRecord
  alias MishkaAutomation.Engine.{Journal, Lines, Needs}
  alias MishkaAutomation.Helpers.OwnerNotice
  alias MishkaAutomation.{Run, Signal, StartCount, Trigger, Workflow}
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Triggers.{Defaults, Gather}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Localized

  @engine %{private: %{ash_oban?: true}}
  @by_hand [:person, :workflow]
  @batch 500
  @quiet_minutes 2
  @soonest 5

  @type limits :: %{per_minute: pos_integer(), most: pos_integer(), hours: pos_integer()}

  @doc """
  The kinds of a start (`started_by_kind`) that wait for no minute, are never turned away and never
  too old: a person's, and another workflow's step's.
  """
  @spec by_hand() :: [atom()]
  def by_hand, do: @by_hand

  @doc """
  What holds the triggers' starts of `workflow`: `per_minute` begin a minute, `most` wait, for
  `hours`. Its own two values count only under its site's.
  """
  @spec limits(map()) :: limits()
  def limits(%{site_id: site_id} = workflow) do
    %{
      per_minute: Defaults.get("per_minute", site_id),
      most: under(workflow.starts_wait_most, Defaults.get("starts_wait_most", site_id)),
      hours: under(workflow.starts_wait_hours, Defaults.get("starts_wait_hours", site_id))
    }
  end

  defp under(nil, site), do: site
  defp under(own, site), do: min(own, site)

  @doc "Why a start waits for its minute, as its signal and its run say it."
  @spec held_note(pos_integer()) :: String.t()
  def held_note(per_minute),
    do:
      plain("default", gettext_noop("It waits: over {$count} starts a minute."),
        count: per_minute
      )

  @doc """
  What fills `workflow` (loaded with `MishkaAutomation.Resources.Fragments.WorkflowStarts.shown/0`)
  so that more is turned away: `{:starts, most}` that wait, or `{:events, most}` that wait to be
  gathered.
  """
  @spec filled(map()) :: {:starts | :events, pos_integer()}
  def filled(workflow) do
    most = limits(workflow).most

    case workflow.gathering_events > 0 and workflow.waiting_starts < most do
      true -> {:events, Gather.limit(workflow.site_id)}
      false -> {:starts, most}
    end
  end

  @doc "Why an event or a call was turned away, in one sentence."
  @spec turned_away_note(pos_integer()) :: String.t()
  def turned_away_note(most),
    do:
      plain("default", gettext_noop("Turned away: {$count} starts already wait."),
        count: Localized.number(most)
      )

  ## The job

  @doc "The uniqueness of a workflow's `:start_waiting` job: one that has not begun."
  @spec one_job() :: keyword()
  def one_job,
    do: [
      period: :infinity,
      states: [:available, :scheduled, :retryable],
      keys: [:primary_key]
    ]

  @doc "Queues the workflow's `:start_waiting` job at `at`, at once when that is not ahead, unless one waits already."
  @spec queue(Workflow.t(), DateTime.t()) :: :ok
  def queue(workflow, at) do
    ahead = if DateTime.after?(at, DateTime.utc_now()), do: [scheduled_at: at], else: []
    AshOban.run_trigger(workflow, :start_waiting, [tenant: workflow.site_id] ++ ahead)
    :ok
  end

  @doc """
  When the next waiting start may begin, by the oldest start of the last minute: once that is a
  minute old, and no sooner than in five seconds, so the starts of a few seconds begin together.
  """
  @spec next_time(DateTime.t() | nil) :: DateTime.t()
  def next_time(oldest) do
    soonest = DateTime.add(DateTime.utc_now(), @soonest, :second)

    case oldest do
      nil -> soonest
      oldest -> Enum.max([DateTime.add(oldest, 60, :second), soonest], DateTime)
    end
  end

  ## What waited too long, and what is told

  @doc """
  The site's sweep: `settle/1` for each workflow whose triggers' starts wait, or that turned
  something away lately.
  """
  @spec sweep(String.t()) :: :ok
  def sweep(site_id) do
    Workflow
    |> Ash.Query.filter(
      not is_nil(turning_away_since) or
        exists(
          runs,
          state == :held and (started_by_kind not in ^@by_hand or held_for == :needs)
        )
    )
    |> read(site_id)
    |> Enum.each(&settle/1)
  end

  defp read(query, site_id) do
    query
    |> Ash.Query.select([
      :id,
      :site_id,
      :name,
      :owner_id,
      :tell_owner,
      :starts_wait_most,
      :starts_wait_hours,
      :turning_away_since
    ])
    |> Ash.Query.load([
      :oldest_waiting_at,
      :oldest_needing_at,
      :waiting_starts,
      :gathering_events
    ])
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  @doc """
  Ends the workflow's starts that waited too long, writes the Control room's line of each minute
  that turned something away, and tells its owner when that is over. Any `MishkaAutomation.Workflow`;
  what it needs is read again, once.
  """
  @spec settle(Workflow.t() | String.t(), String.t()) :: :ok
  def settle(id, site_id) do
    Workflow
    |> Ash.Query.filter(id == ^id)
    |> read(site_id)
    |> Enum.each(&settle/1)
  end

  defp settle(workflow) do
    limits = limits(workflow)
    before = DateTime.add(DateTime.utc_now(), -limits.hours, :hour)

    if older?(workflow.oldest_needing_at, before), do: needed_too_long(workflow, limits, before)
    if older?(workflow.oldest_waiting_at, before), do: too_old(workflow, limits, before)
    if workflow.turning_away_since, do: turned_away(workflow, limits)
    :ok
  end

  defp older?(nil, _before), do: false
  defp older?(oldest, before), do: DateTime.compare(oldest, before) == :lt

  ## Too old

  defp too_old(workflow, limits, before) do
    runs =
      Ash.Query.filter(Run, started_by_kind not in ^@by_hand and held_for != :needs)

    case end_too_old(runs, workflow, too_old_reason(limits.hours), before, 0) do
      0 -> :ok
      count -> too_old_told(workflow, limits, count)
    end
  end

  # Whoever started them: nothing they need came back in time. Each says what, as it stands now.
  defp needed_too_long(workflow, limits, before) do
    short = workflow |> needed(before) |> Needs.missing(workflow.site_id) |> Needs.short()
    reason = needed_reason(limits.hours, short)
    runs = Ash.Query.filter(Run, held_for == :needs)

    case end_too_old(runs, workflow, reason, before, 0) do
      0 -> :ok
      count -> needed_told(workflow, limits, count, short)
    end
  end

  defp needed(workflow, before) do
    Run
    |> Ash.Query.filter(
      workflow_id == ^workflow.id and state == :held and held_for == :needs and
        inserted_at < ^before
    )
    |> Ash.Query.select([:needs])
    |> Ash.Query.distinct([:needs])
    |> Ash.read!(tenant: workflow.site_id, authorize?: false)
    |> Enum.flat_map(& &1.needs)
  end

  @doc "Why a start that waited its `hours` for something missing (`MishkaAutomation.Engine.Needs.short/1`) was not started, in one sentence."
  @spec needed_reason(pos_integer(), String.t()) :: String.t()
  def needed_reason(hours, ""), do: too_old_reason(hours)

  def needed_reason(hours, short),
    do:
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{It waited 1 hour and was not started: {$what}.}}\n* {{It waited {$count} hours and was not started: {$what}.}}"
        ),
        count: hours,
        what: short
      )

  @doc "Why a start that waited its `hours` was not started, in one sentence."
  @spec too_old_reason(pos_integer()) :: String.t()
  def too_old_reason(hours),
    do:
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{It waited 1 hour and was not started.}}\n* {{It waited {$count} hours and was not started.}}"
        ),
        count: hours
      )

  @doc """
  `count` events `trigger` gathered waited too long (`MishkaAutomation.Triggers.Gather`): they are
  counted as its starts are, and its workflow's owner is told, once a day.
  """
  @spec lost(Trigger.t(), pos_integer()) :: :ok
  def lost(trigger, count) do
    count_lost(trigger.workflow_id, trigger.id, count, trigger.site_id)

    Workflow
    |> Ash.Query.filter(id == ^trigger.workflow_id)
    |> read(trigger.site_id)
    |> Enum.each(&too_old_told(&1, limits(&1), count))
  end

  # In batches, so a queue of thousands is never one statement or one list in memory.
  defp end_too_old(query, workflow, reason, before, ended) do
    ids =
      query
      |> Ash.Query.filter(
        workflow_id == ^workflow.id and state == :held and
          fragment("coalesce(?, ?)", held_until, inserted_at) < ^before
      )
      |> Ash.Query.select([:id])
      |> Ash.Query.sort(id: :asc)
      |> Ash.Query.limit(@batch)
      |> Ash.read!(tenant: workflow.site_id, authorize?: false)
      |> Enum.map(& &1.id)

    runs = cancel(ids, reason, workflow.site_id)
    Enum.each(runs, &Lines.run_cancelled/1)
    count_too_old(runs, workflow)

    case length(ids) do
      @batch -> end_too_old(query, workflow, reason, before, ended + length(runs))
      _fewer -> ended + length(runs)
    end
  end

  defp cancel([], _reason, _site_id), do: []

  defp cancel(ids, reason, site_id) do
    %Ash.BulkResult{status: :success, records: runs} =
      Run
      |> Ash.Query.filter(id in ^ids)
      |> Ash.bulk_update(:too_old, %{reason: reason},
        tenant: site_id,
        authorize?: false,
        strategy: :atomic,
        return_records?: true,
        return_errors?: true,
        notify?: true
      )

    runs
  end

  # A run keeps no trigger, its signal does. A signal trimmed since is counted for the trigger of
  # the start the run began at.
  defp count_too_old([], _workflow), do: :ok

  defp count_too_old(runs, workflow) do
    ids = Enum.map(runs, & &1.id)

    of_run =
      Signal
      |> Ash.Query.filter(run_id in ^ids and not is_nil(trigger_id))
      |> Ash.Query.select([:run_id, :trigger_id])
      |> Ash.read!(tenant: workflow.site_id, authorize?: false)
      |> Map.new(&{&1.run_id, &1.trigger_id})

    of_start = fn -> triggers(workflow) end

    runs
    |> Enum.reduce({%{}, nil}, fn run, {counts, starts} ->
      starts = if is_map_key(of_run, run.id), do: starts, else: starts || of_start.()
      trigger = of_run[run.id] || starts[run.start_key]
      {Map.update(counts, trigger, 1, &(&1 + 1)), starts}
    end)
    |> elem(0)
    |> Map.delete(nil)
    |> Enum.each(fn {trigger_id, count} ->
      count_lost(workflow.id, trigger_id, count, workflow.site_id)
    end)
  end

  defp count_lost(workflow_id, trigger_id, count, site_id) do
    StartCount
    |> Ash.Changeset.for_create(
      :add,
      %{workflow_id: workflow_id, trigger_id: trigger_id, minute: minute(), too_old: count},
      tenant: site_id,
      context: @engine
    )
    |> Ash.create!()
  end

  defp triggers(workflow) do
    Trigger
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.Query.select([:id, :start_key])
    |> Ash.read!(tenant: workflow.site_id, authorize?: false)
    |> Map.new(&{&1.start_key, &1.id})
  end

  defp needed_told(workflow, limits, count, short) do
    case mark?(workflow, :too_old_told, %{on: SiteClock.today(workflow.site_id)}) do
      true ->
        body =
          plain(
            "default",
            gettext_noop(
              ~s(.input {$count :number}\n.match $count\none {{1 start of "{$workflow}" waited {$hours} h and was not started: {$what}. Open its run to start it by hand.}}\n* {{{$count} starts of "{$workflow}" waited {$hours} h and were not started: {$what}. Open a run to start it by hand.}})
            ),
            count: count,
            workflow: workflow.name,
            hours: limits.hours,
            what: short
          )

        notice(workflow, "too_old", gettext_noop("Starts waited too long"), body, :warn)

      false ->
        :ok
    end
  end

  defp too_old_told(workflow, limits, count) do
    case mark?(workflow, :too_old_told, %{on: SiteClock.today(workflow.site_id)}) do
      true ->
        body =
          plain(
            "default",
            gettext_noop(
              ~s(.input {$count :number}\n.match $count\none {{1 start of "{$workflow}" waited {$hours} h and was not started. Open its run to start it by hand.}}\n* {{{$count} starts of "{$workflow}" waited {$hours} h and were not started. Open a run to start it by hand.}})
            ),
            count: count,
            workflow: workflow.name,
            hours: limits.hours
          )

        notice(workflow, "too_old", gettext_noop("Starts waited too long"), body, :warn)

      false ->
        :ok
    end
  end

  ## Turned away

  @doc """
  Something was turned away from these workflows of `site_id`: the owner of each is told once, as its
  spell begins (`MishkaAutomation.Triggers.TurnedAway.flush/0`). One read for all of them while the
  spells go on.
  """
  @spec turning_away([String.t()], String.t()) :: :ok
  def turning_away([], _site_id), do: :ok

  def turning_away(workflow_ids, site_id) do
    Workflow
    |> Ash.Query.filter(id in ^workflow_ids and is_nil(turning_away_since))
    |> read(site_id)
    |> Enum.each(fn workflow ->
      if mark?(workflow, :turning_away, %{}), do: began(workflow)
    end)
  end

  defp began(workflow) do
    {what, most} = filled(workflow)

    body =
      plain("default", began_text(what), count: Localized.number(most), workflow: workflow.name)

    notice(workflow, "turned_away", gettext_noop("Starts are turned away"), body, :warn)
  end

  defp began_text(:starts),
    do:
      gettext_noop(
        "{$count} starts of \"{$workflow}\" already wait, as many as may. New events and calls are turned away until some of them begin."
      )

  defp began_text(:events),
    do:
      gettext_noop(
        "{$count} events already wait to be gathered for \"{$workflow}\", as many as may. New events and calls are turned away until a run takes some of them."
      )

  defp turned_away(workflow, limits) do
    :ok = tell(workflow, limits)

    recent = DateTime.add(minute(), -@quiet_minutes, :minute)

    StartCount
    |> Ash.Query.filter(workflow_id == ^workflow.id and turned_away > 0 and minute >= ^recent)
    |> Ash.exists?(tenant: workflow.site_id, authorize?: false)
    |> if(do: :ok, else: over(workflow))
  end

  defp over(%{turning_away_since: since} = workflow) do
    if mark?(workflow, :turned_away_over, %{}) do
      from = %{DateTime.truncate(since, :second) | second: 0}

      count =
        StartCount
        |> Ash.Query.filter(workflow_id == ^workflow.id and minute >= ^from)
        |> Ash.sum!(:turned_away, tenant: workflow.site_id, authorize?: false, default: 0)

      body =
        plain(
          "default",
          gettext_noop(
            "Nothing is turned away from \"{$workflow}\" any more. Events and calls turned away while too many starts waited: {$count}."
          ),
          count: Localized.number(count),
          workflow: workflow.name
        )

      notice(workflow, "turned_away", gettext_noop("Starts may wait again"), body, :info)
    end

    :ok
  end

  # The Control room lists lines of runs, so a minute's line stands with the start that has waited
  # longest, or with the workflow's newest run when none waits any more.
  defp tell(workflow, limits) do
    case told(workflow) do
      [] -> :ok
      rows -> tell(workflow, limits, rows)
    end
  end

  defp told(workflow) do
    %Ash.BulkResult{status: :success, records: rows} =
      StartCount
      |> Ash.Query.filter(
        workflow_id == ^workflow.id and turned_away > 0 and is_nil(told_at) and
          minute < ^minute()
      )
      |> Ash.bulk_update(:told, %{},
        tenant: workflow.site_id,
        authorize?: false,
        strategy: :atomic,
        return_records?: true,
        return_errors?: true
      )

    rows
  end

  defp tell(workflow, limits, rows) do
    case line_run(workflow) do
      nil ->
        :ok

      run ->
        rows
        |> Enum.group_by(& &1.minute, & &1.turned_away)
        |> Enum.sort_by(&elem(&1, 0), DateTime)
        |> Enum.map(fn {minute, counts} -> line(minute, Enum.sum(counts), limits) end)
        |> then(&Journal.write_many(run, &1))
        |> then(fn {:ok, _lines} -> :ok end)
    end
  end

  defp line(minute, count, limits) do
    message =
      plain(
        "default",
        gettext_noop(
          "{$count} calls were turned away in a minute: {$waiting} starts of the workflow already waited."
        ),
        count: Localized.number(count),
        waiting: Localized.number(limits.most)
      )

    {"starts_turned_away",
     [
       message: message,
       meta: %{"count" => count},
       at: DateTime.add(minute, 60, :second),
       key: "starts_turned_away:#{DateTime.to_unix(minute)}"
     ]}
  end

  defp line_run(workflow) do
    of_workflow = Ash.Query.filter(Run, workflow_id == ^workflow.id)

    waiting = of_workflow |> Ash.Query.filter(state == :held) |> Ash.Query.sort(id: :asc)
    newest = Ash.Query.sort(of_workflow, inserted_at: :desc)

    Enum.find_value([waiting, newest], fn query ->
      query
      |> Ash.Query.select([:id, :site_id])
      |> Ash.Query.limit(1)
      |> Ash.read_one!(tenant: workflow.site_id, authorize?: false)
    end)
  end

  ## The owner

  # Whether this server's write is the one that tells: each action's own filter lets one through.
  defp mark?(workflow, action, arguments) do
    workflow
    |> Ash.Changeset.for_update(action, arguments, tenant: workflow.site_id, authorize?: false)
    |> Ash.update()
    |> case do
      {:ok, _marked} -> true
      {:error, error} -> if marked_elsewhere?(error), do: false, else: raise(error)
    end
  end

  defp marked_elsewhere?(%{errors: [_ | _] = errors}), do: Enum.all?(errors, &marked_elsewhere?/1)
  defp marked_elsewhere?(error), do: is_struct(error, StaleRecord)

  defp notice(workflow, kind, title, body, severity) do
    OwnerNotice.send(workflow, %{
      type: "automation:starts:#{kind}",
      title: title,
      body: body,
      severity: severity,
      icon: "hero-clock",
      link: Routes.workflow_path(workflow.id, link(kind)),
      open: gettext("Open the workflow"),
      metadata: %{"workflow_id" => workflow.id},
      purpose: "automation_starts_#{kind}",
      about: {Workflow, workflow.id},
      key: "#{workflow.id}/#{severity}/#{DateTime.to_unix(DateTime.utc_now())}"
    })

    :ok
  end

  defp link("too_old"), do: "runs"
  defp link(_turned_away), do: "triggers"

  defp minute, do: %{DateTime.utc_now(:second) | second: 0}
end
