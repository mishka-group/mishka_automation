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

  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Settings.Features
  alias MishkaAutomationWeb.Design
  alias MishkaCmsCore.Localized

  @doc """
  Every installed trigger type a page shows (chat only while it is on). While no plugin adds a
  chat trigger, "A chat message" stands in before the signal: no workflow starts that way yet, and
  its card says it comes with the channels plugin (`stand_in?: true`).
  """
  @spec kinds() :: [map()]
  def kinds do
    infos = Plugins.infos(:trigger_types)

    kinds =
      for info <- infos,
          info.key != "chat" or Features.on?(:chat),
          do: Map.merge(info, Map.take(info.module.info(), [:icon, :example]))

    if Enum.any?(infos, &(&1.key == "chat")), do: kinds, else: with_chat_stand_in(kinds)
  end

  @doc """
  The installed trigger types alone (`kinds/0` without the chat stand-in): what a page may offer
  for a workflow to start from.
  """
  @spec installed_kinds() :: [map()]
  def installed_kinds, do: Enum.reject(kinds(), & &1[:stand_in?])

  @doc """
  The "Starts from" filter's options of the Workflows list, `{label, stored value}` for each
  installed trigger type. A workflow whose stored kind no plugin adds any more has no option.
  """
  @spec filter_options() :: [{String.t(), String.t()}]
  def filter_options do
    known = Design.trigger_kinds()

    for kind <- installed_kinds() do
      case Enum.find(known, &(Atom.to_string(&1) == kind.key)) do
        nil -> {kind.label, kind.key}
        atom -> {Design.trigger_option(atom), kind.key}
      end
    end
  end

  # TODO: drop the stand-in once the channels plugin registers its chat trigger type
  defp with_chat_stand_in(kinds) do
    chat = %{
      key: "chat",
      label: gettext("A chat message"),
      summary: gettext("Someone writes to a team of bots in a connected platform."),
      icon: "chat",
      example: "team: Newsroom · a link in a message",
      stand_in?: true
    }

    {before, signal} = Enum.split_while(kinds, &(&1.key != "signal"))
    before ++ [chat | signal]
  end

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
  def host(nil), do: nil

  def host(site_id) do
    case Ash.get(MishkaCmsCore.Runtime.Site, site_id, action: :read_any, authorize?: false) do
      {:ok, %{host: host}} when is_binary(host) -> host
      _none -> nil
    end
  end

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
  def detail(%{type: "schedule", settings: settings}) do
    zone = settings["timezone"] || "Etc/UTC"

    case settings["missed"] do
      "skip" -> gettext("{$zone} · a missed time is skipped", zone: zone)
      "each" -> gettext("{$zone} · every missed time runs", zone: zone)
      _once -> gettext("{$zone} · a missed time runs once", zone: zone)
    end
  end

  def detail(%{type: "webhook", settings: %{"verify" => "address"}}),
    do: gettext("Another service calls its address, which holds its secret.")

  def detail(%{type: "webhook", settings: %{"verify" => "none"}}),
    do: gettext("Anyone with the address can start it.")

  def detail(%{type: "webhook"}),
    do: gettext("Another service calls its address and signs the call.")

  def detail(%{type: "event", settings: settings}),
    do: Enum.join([event_when(settings) | own_changes(settings)], " · ")

  def detail(%{type: "event"}), do: gettext("Every time the event happens.")
  def detail(%{type: "signal"}), do: gettext("Sent by another workflow or an extension.")
  def detail(%{type: type}), do: module(type).info().summary

  defp event_when(%{"only_when" => only}) when is_binary(only) and only != "",
    do: gettext("Only when {$condition}", condition: only)

  defp event_when(_settings), do: gettext("Every time the event happens.")

  defp own_changes(%{"own_changes" => "start"}),
    do: [gettext("Its own runs' changes start it again, up to the site's limit.")]

  defp own_changes(_settings), do: []

  @doc """
  The "last" line of a trigger card: the later of when it last fired (`last_fired_at`) and when a
  run last began at its start (`last_run_at`, when loaded), or "never".
  """
  @spec last(MishkaAutomation.Trigger.t()) :: String.t()
  def last(trigger) do
    case [trigger.last_fired_at, last_run_at(trigger)] |> Enum.reject(&is_nil/1) do
      [] -> gettext("last: never")
      times -> gettext("last: {$when}", when: Localized.ago(Enum.max(times, DateTime)))
    end
  end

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
          when: Localized.ago(at),
          count: count
        )

      _other_day ->
        nil
    end
  end

  def deep_stops(_trigger, _today), do: nil

  @doc "The second line of a trigger card: when it fires next, or how it fires."
  @spec next(MishkaAutomation.Trigger.t()) :: String.t()
  def next(%{on: false}), do: gettext("off: it starts nothing")

  def next(%{type: "schedule", next_at: %DateTime{} = at}),
    do: gettext("next: {$when}", when: Localized.ago(at))

  def next(%{type: "webhook", settings: %{"verify" => "hmac_sha256"}}),
    do: gettext("signed with a header")

  def next(%{type: "webhook"}), do: gettext("fires with the call")
  def next(%{type: "event"}), do: gettext("fires with the event")
  def next(%{type: "signal"}), do: gettext("fires with the signal")
  def next(%{type: "manual"}), do: gettext("Anyone who may run it can press Run now")
  def next(_trigger), do: ""

  @doc "A signal's outcome as the log says it."
  @spec outcome(atom()) :: String.t()
  def outcome(:started), do: gettext("started a run")
  def outcome(:repeated), do: gettext("started nothing: repeated id")
  def outcome(:queued), do: gettext("queued a run: waits for a free slot")
  def outcome(:skipped), do: gettext("skipped")
  def outcome(:refused), do: gettext("refused")
  def outcome(:failed), do: gettext("could not start")
  def outcome(_other), do: gettext("started nothing")

  @doc "The colour of a signal's outcome in the dark log (#31): green, grey, amber, rose."
  @spec tone(atom()) :: String.t()
  def tone(outcome) when outcome in [:started, :queued], do: "text-[#5fd39a]"
  def tone(:repeated), do: "text-[#8a877f]"
  def tone(:skipped), do: "text-[#e9b949]"
  def tone(_refused_or_failed), do: "text-[#f08a8a]"
end
