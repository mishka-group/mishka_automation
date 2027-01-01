# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.Words do
  @moduledoc """
  What the Triggers tab and the Settings page's Triggers part say about a trigger and a signal, in
  one place so both say the same: a trigger type's label and icon, a card's detail and its
  "last" and "next" lines, its code box, the site's host, a signal's outcome word and tone.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels.Rooms
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Triggers.{Gather, Taps, Waiting}
  alias MishkaAutomationWeb.{Design, Needs}
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Workflow.Tabs.Settings
  alias MishkaCmsCore.Localized

  @places ~w(manual schedule event webhook chat signal)

  @doc """
  Every installed trigger type a page shows. A kind no plugin adds is never shown.
  """
  @spec kinds() :: [map()]
  def kinds do
    for info <- Plugins.infos(:trigger_types),
        do: Map.merge(info, Map.take(info.module.info(), [:icon, :example]))
  end

  @doc """
  The "Starts from" filter's options of the Workflows list, `{label, stored value}` for each
  installed trigger type, in the design's order. A workflow whose stored kind no plugin adds any
  more has no option.
  """
  @spec filter_options() :: [{String.t(), String.t()}]
  def filter_options do
    known = Design.trigger_kinds()

    for kind <- Enum.sort_by(kinds(), &place(&1.key)) do
      case Enum.find(known, &(Atom.to_string(&1) == kind.key)) do
        nil -> {kind.label, kind.key}
        atom -> {Design.trigger_option(atom), kind.key}
      end
    end
  end

  # A kind the design does not name stands after its own, in the order it came.
  defp place(key), do: Enum.find_index(@places, &(&1 == key)) || length(@places)

  @doc "The colour of a trigger kind's tile on the Settings page (`MishkaAutomationWeb.Settings.Frame.tile/1`)."
  @spec kind_tone(String.t()) :: atom()
  def kind_tone("manual"), do: :l
  def kind_tone("schedule"), do: :g
  def kind_tone("webhook"), do: :b
  def kind_tone("event"), do: :a
  def kind_tone("chat"), do: :g
  def kind_tone(_signal_or_other), do: :l

  @doc """
  What a trigger kind is, as the Settings page's Triggers part says it: a longer sentence than the
  kind's own `summary` for Automation's kinds, the summary for a kind another plugin adds.
  """
  @spec settings_text(map()) :: String.t()
  def settings_text(%{key: "manual"}),
    do: gettext("A button in the admin: anyone who may run the workflow presses Run now.")

  def settings_text(%{key: "schedule"}),
    do: gettext("A cron line for each workflow, kept by the job queue.")

  def settings_text(%{key: "webhook"}),
    do:
      gettext(
        "Another service calls an address of this site. The signature is checked on the raw body."
      )

  def settings_text(%{key: "event"}),
    do: gettext("Any \"after\" event of the CMS or of an extension.")

  def settings_text(%{key: "chat"}),
    do:
      gettext(
        "Somebody writes to the site's bot. A run it starts asks a person before each step that changes something."
      )

  def settings_text(%{key: "signal"}),
    do: gettext("Another workflow or an extension reports something, like a label on an issue.")

  def settings_text(%{summary: summary}), do: summary

  @doc "The type module of a trigger, the manual one when its type is not installed any more."
  @spec module(String.t()) :: module()
  def module(key) do
    case Plugins.fetch(:trigger_types, key) do
      {:ok, module} -> module
      :error -> MishkaAutomation.TriggerType.Manual
    end
  end

  @doc "The host of `site_id`, for a webhook's address; nil when the site has none."
  @spec host(String.t() | nil) :: String.t() | nil
  defdelegate host(site_id), to: MishkaAutomation.Channels.Accounts

  @doc "The code box of a trigger card."
  @spec code(MishkaAutomation.Trigger.t(), String.t() | nil) :: String.t()
  def code(trigger, host),
    do: module(trigger.type).code(trigger.settings, %{trigger: trigger, host: host})

  @doc """
  Whether a trigger card's code box is what a person may copy and use: not a webhook whose address
  holds its secret, which the card shows sealed (`MishkaAutomation.TriggerType.Webhook.sealed?/1`).
  """
  @spec copyable?(MishkaAutomation.Trigger.t()) :: boolean()
  def copyable?(%{type: "webhook", settings: settings}),
    do: not MishkaAutomation.TriggerType.Webhook.sealed?(settings)

  def copyable?(_trigger), do: true

  @doc "The line under a trigger's title."
  @spec detail(MishkaAutomation.Trigger.t()) :: String.t()
  def detail(%{type: "schedule", settings: settings} = trigger) do
    zone = zone(settings, trigger.site_id)

    case settings["missed"] do
      "skip" -> gettext("{$zone} · a missed time is skipped", zone: zone)
      "each" -> gettext("{$zone} · every missed time runs", zone: zone)
      _once -> gettext("{$zone} · a missed time runs once", zone: zone)
    end
  end

  def detail(%{type: "webhook", settings: settings} = trigger),
    do: Enum.join([call(settings) | gathers(trigger)], " · ")

  def detail(%{type: "event", settings: %{} = settings} = trigger),
    do:
      Enum.join(
        [event_when(settings) | answers(settings) ++ own_changes(settings) ++ gathers(trigger)],
        " · "
      )

  def detail(%{type: "event"}), do: gettext("Every time the event happens.")

  def detail(%{type: "chat", settings: settings, site_id: site_id}),
    do:
      Rooms.name(site_id, settings["channel"]) ||
        gettext("The room it listens in is not here any more.")

  def detail(%{type: "signal"}), do: gettext("Sent by another workflow or an extension.")
  def detail(%{type: type}), do: module(type).info().summary

  defp zone(settings, site_id) do
    case SiteClock.follows?(settings) do
      true -> SiteClock.same_text(site_id)
      false -> SiteClock.zone_name(settings["timezone"])
    end
  end

  defp call(%{"verify" => "address"}),
    do: gettext("Another service calls its address, which holds its secret.")

  defp call(%{"verify" => "none"}), do: gettext("Anyone with the address can start it.")
  defp call(_signed), do: gettext("Another service calls its address and signs the call.")

  # What a trigger that gathers puts into one run (`MishkaAutomation.Triggers.Gather`).
  defp gathers(trigger) do
    case Gather.gathers?(trigger) do
      true ->
        %{most: most, seconds: seconds} = Gather.plan(trigger.settings)

        [
          gettext("Gathers up to {$count} events or {$time}",
            count: Localized.number(most),
            time: Settings.duration(seconds)
          )
        ]

      false ->
        []
    end
  end

  # An action waits for this one (`MishkaAutomation.Triggers.Answer`).
  defp answers(%{"delivery" => "answer"} = settings) do
    case settings["fallback"] do
      "refuse" ->
        [gettext("Answers the action that waits for it; with no answer in time it is refused.")]

      _pass ->
        [gettext("Answers the action that waits for it; with no answer in time it goes on.")]
    end
  end

  defp answers(_background), do: []

  @doc """
  What the card of a trigger that answers says when an older one of another workflow answers the
  event for the site (`MishkaAutomation.Triggers.Taps.answering/2`), so this one is not asked; nil
  otherwise.
  """
  @spec not_asked(MishkaAutomation.Trigger.t()) :: String.t() | nil
  def not_asked(%{settings: %{"delivery" => "answer", "event" => event}, on: true} = trigger) do
    case Taps.answering(event, trigger.site_id) do
      %{workflow_id: id} when id != trigger.workflow_id ->
        gettext("Another workflow answers this event first, so this one is not asked.")

      _this_one ->
        nil
    end
  end

  def not_asked(_trigger), do: nil

  defp event_when(%{"only_when" => only}) when is_binary(only) and only != "",
    do: gettext("Only when {$condition}", condition: only)

  defp event_when(_settings), do: gettext("Every time the event happens.")

  defp own_changes(%{"own_changes" => "start"}),
    do: [gettext("Its own runs' changes start it again, up to the site's limit.")]

  defp own_changes(_settings), do: []

  @doc """
  The "last" line of a trigger card: the later of when it last fired (`last_fired_at`) and when a
  run last began at its start outside the sandbox (`last_run_at`, when loaded), or "never". A run in
  memory leaves neither, so a workflow that runs there says when it last ran (`in_memory_at`,
  `MishkaAutomation.Memory.Stats.last_at/2`), when that is later.
  """
  @spec last(MishkaAutomation.Trigger.t(), DateTime.t() | nil) :: String.t()
  def last(trigger, in_memory_at \\ nil) do
    durable = [trigger.last_fired_at, last_run_at(trigger)] |> Enum.reject(&is_nil/1)

    case Enum.max(List.wrap(in_memory_at) ++ durable, DateTime, fn -> nil end) do
      nil ->
        gettext("last: never")

      ^in_memory_at ->
        gettext("last run in memory: {$when}", when: WorkflowParts.ago(in_memory_at))

      at ->
        gettext("last: {$when}", when: WorkflowParts.ago(at))
    end
  end

  @doc """
  Why no start of `workflow` starts anything now, which its cards say in place of when they fire next:
  it is archived or paused; nil when they do.
  """
  @spec rests(map()) :: String.t() | nil
  def rests(%{state: :archived}), do: gettext("archived: it starts nothing")
  def rests(%{state: :paused}), do: gettext("paused: it starts nothing")
  def rests(_workflow), do: nil

  defp last_run_at(%{last_run_at: %DateTime{} = at}), do: at
  defp last_run_at(_trigger), do: nil

  @doc """
  What a trigger card says when a tap refused hops of a chain of workflows for their depth today
  (`MishkaAutomation.Triggers.DeepStops`), with the last time; nil on any other day.
  """
  @spec deep_stops(map(), Date.t()) :: String.t() | nil
  def deep_stops(
        %{deep_stops: count, deep_stopped_on: on, deep_stopped_at: %DateTime{} = at},
        today
      )
      when is_integer(count) and count > 0 do
    case Date.compare(on, today) do
      :eq ->
        gettext(
          ".input {$count :number}\n.match $count\none {{Stopped once today: the chain was deeper than the site allows. Last {$when}.}}\n* {{Stopped {$count} times today: the chain was deeper than the site allows. Last {$when}.}}",
          when: WorkflowParts.ago(at),
          count: count
        )

      _other_day ->
        nil
    end
  end

  def deep_stops(_trigger, _today), do: nil

  @doc """
  What a trigger card says of the events that came today while its "Only when" did not hold: they
  start nothing and are only counted (`MishkaAutomation.Triggers.TurnedAway`); nil when none came.
  """
  @spec unmatched(map()) :: String.t() | nil
  def unmatched(%{unmatched_today: count}) when is_integer(count) and count > 0,
    do:
      gettext(
        ~s(.input {$count :number}\n.match $count\none {{Its event came once today and "Only when" did not match, so nothing started.}}\n* {{Its event came {$count} times today and "Only when" did not match, so nothing started.}}),
        count: count
      )

  def unmatched(_none), do: nil

  @doc """
  What a trigger card says when the last thing it heard started nothing, with why
  (`MishkaAutomation.Triggers.Unstarted`).
  """
  @spec unstarted(MishkaAutomation.Signal.t()) :: String.t()
  def unstarted(%{note: note, inserted_at: at}),
    do:
      gettext("The last time started nothing, {$when}: {$why}",
        when: WorkflowParts.ago(at),
        why: note
      )

  @doc """
  What a workflow says of its starts that wait, for a tool that is off first
  (`MishkaAutomationWeb.Needs.line/1`), and of the events and calls turned
  away (`MishkaAutomation.Triggers.Waiting`), a sentence each, none on a quiet day. Takes a workflow
  with `MishkaAutomation.Resources.Fragments.WorkflowStarts.shown/0` loaded.
  """
  @spec waiting(map(), DateTime.t()) :: [String.t()]
  def waiting(workflow, now \\ DateTime.utc_now())

  def waiting(%{waiting_starts: waiting} = workflow, now) when is_integer(waiting) do
    lately = max(workflow.turned_away_now || 0, workflow.turned_away_before || 0)

    Enum.reject(
      [
        Needs.line(workflow),
        if(needing?(workflow),
          do: oldest(workflow.oldest_needing_at, now),
          else: waiting(waiting, workflow.oldest_waiting_at, now)
        ),
        gathering(workflow.gathering_events || 0, workflow.oldest_gathering_at, now),
        turned_away(lately, workflow.turned_away_today || 0, workflow),
        too_old(workflow.too_old_today || 0)
      ],
      &is_nil/1
    )
  end

  def waiting(_not_loaded, _now), do: []

  # The starts that wait for something are among those that wait: one sentence counts them.
  defp needing?(%{needs_text: text, needing_starts: count}),
    do: is_binary(text) and is_integer(count) and count > 0

  defp needing?(_not_loaded), do: false

  defp oldest(%DateTime{} = at, now),
    do: gettext("The oldest has waited {$time}.", time: lasted(DateTime.diff(now, at)))

  defp oldest(nil, _now), do: nil

  defp waiting(0, _oldest, _now), do: nil

  defp waiting(count, oldest, now),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 start waits. It has waited {$time}.}}\n* {{{$count} starts wait. The oldest has waited {$time}.}}",
        count: count,
        time: lasted(DateTime.diff(now, oldest))
      )

  defp gathering(0, _oldest, _now), do: nil

  defp gathering(count, oldest, now),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 event waits to be gathered. It has waited {$time}.}}\n* {{{$count} events wait to be gathered. The oldest has waited {$time}.}}",
        count: count,
        time: lasted(DateTime.diff(now, oldest))
      )

  defp turned_away(0, 0, _workflow), do: nil

  defp turned_away(0, today, _workflow),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 call was turned away today, as too many starts waited.}}\n* {{{$count} calls were turned away today, as too many starts waited.}}",
        count: today
      )

  defp turned_away(lately, _today, workflow) do
    {what, most} = Waiting.filled(workflow)
    turned_away_by(what, lately, Localized.number(most))
  end

  defp turned_away_by(:starts, count, most),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 call was turned away in the last minute: {$waiting} starts already wait.}}\n* {{{$count} calls were turned away in the last minute: {$waiting} starts already wait.}}",
        count: count,
        waiting: most
      )

  defp turned_away_by(:events, count, most),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 call was turned away in the last minute: {$waiting} events already wait to be gathered.}}\n* {{{$count} calls were turned away in the last minute: {$waiting} events already wait to be gathered.}}",
        count: count,
        waiting: most
      )

  defp too_old(0), do: nil

  defp too_old(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 start waited too long today and was not started. Its run can be started by hand.}}\n* {{{$count} starts waited too long today and were not started. Their runs can be started by hand.}}",
        count: count
      )

  @doc ~s(How long something lasts, in its largest whole unit: "less than a minute", "3 minutes", "2 hours", "4 days".)
  @spec lasted(integer()) :: String.t()
  def lasted(seconds) when seconds < 60, do: gettext("less than a minute")
  def lasted(seconds) when seconds < 3600, do: Settings.duration(div(seconds, 60) * 60)
  def lasted(seconds) when seconds < 86_400, do: Settings.duration(div(seconds, 3600) * 3600)
  def lasted(seconds), do: Settings.duration(div(seconds, 86_400) * 86_400)

  @doc """
  What the Triggers tab says of the events and calls that start nothing anyway and were only counted
  today, past the signals a trigger keeps a minute (`MishkaAutomation.Triggers.TurnedAway.logs?/1`).
  """
  @spec unlogged(map()) :: String.t() | nil
  def unlogged(%{unlogged_today: count}) when is_integer(count) and count > 0,
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 more call started nothing today (refused, repeated or skipped). It is counted here, not listed in the signals.}}\n* {{{$count} more calls started nothing today (refused, repeated or skipped). They are counted here, not listed in the signals.}}",
        count: count
      )

  def unlogged(_none), do: nil

  @doc "The second line of a trigger card: when it fires next, or how it fires."
  @spec next(MishkaAutomation.Trigger.t()) :: String.t()
  def next(%{on: false}), do: gettext("off: it starts nothing")

  def next(%{type: "schedule", next_at: %DateTime{} = at}),
    do: gettext("next: {$when}", when: Localized.ago(at))

  def next(%{type: "webhook", settings: %{"verify" => "hmac_sha256"}}),
    do: gettext("signed with a header")

  def next(%{type: "webhook"}), do: gettext("fires with the call")
  def next(%{type: "event"}), do: gettext("fires with the event")
  def next(%{type: "chat"}), do: gettext("fires with the message")
  def next(%{type: "signal"}), do: gettext("fires with the signal")
  def next(%{type: "manual"}), do: gettext("Anyone who may run it can press Run now")
  def next(_trigger), do: ""

  @doc "A signal's outcome as the log says it."
  @spec outcome(atom()) :: String.t()
  def outcome(:started), do: gettext("started a run")
  def outcome(:woke), do: gettext("woke a bot")
  def outcome(:repeated), do: gettext("started nothing: repeated id")
  def outcome(:queued), do: gettext("queued a run: waits its turn")
  def outcome(:skipped), do: gettext("skipped")
  def outcome(:refused), do: gettext("refused")
  def outcome(:failed), do: gettext("could not start")
  def outcome(_other), do: gettext("started nothing")

  @doc "The colour of a signal's outcome in the dark log (#31): green, grey, amber, rose."
  @spec tone(atom()) :: String.t()
  def tone(outcome) when outcome in [:started, :queued, :woke], do: "text-[#5fd39a]"
  def tone(:repeated), do: "text-[#8a877f]"
  def tone(:skipped), do: "text-[#e9b949]"
  def tone(_refused_or_failed), do: "text-[#f08a8a]"
end
