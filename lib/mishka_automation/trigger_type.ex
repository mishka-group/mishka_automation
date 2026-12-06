# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TriggerType do
  @moduledoc """
  A kind of trigger: what may start a run of a workflow (#15, #56). The core's are by hand, on a
  schedule, a webhook, a CMS event and a signal; another extension adds its own on
  `"automation:trigger_types"` (`MishkaAutomation.Plugins`), and the Triggers tab, its form and
  the Settings page draw it from this module alone.

      defmodule MyExtension.TriggerTypes.Inbox do
        use MishkaAutomation.TriggerType,
          key: "my_extension.inbox",
          label: "A new email",
          summary: "An email reaches the inbox.",
          settings: MyExtension.TriggerTypes.Inbox.Settings,
          icon: "chat",
          started_by: :source,
          source: "inbox",
          example: "support@site.test"

        use Gettext, backend: MishkaCmsCore.Gettext

        @impl true
        def title(%{"address" => address}), do: gettext("Mail to %{address}", address: address)

        @impl true
        def code(%{"address" => address}, _context), do: address
      end

  The values are checked when the type compiles, and its text is translated by `info/0`
  (`GuardedStruct.Contract`).

  Such a type fires a trigger of its own through `MishkaAutomation.Triggers.fire/2` (or the named
  signals of `MishkaAutomation.Triggers.signal/4`); a run it starts goes through
  `MishkaAutomation.start_run` with its `started_by`, so the checks before a start, the site
  switch and the "already running" rule hold for it as for the core's.

  `settings` is stored as a map with string keys after the settings module (a guarded_struct, or
  nil for none) has built it. A type that fires on a clock answers `next_at/2`.
  """

  use GuardedStruct

  guardedstruct gettext: MishkaCmsCore.Gettext do
    field :key, String.t(),
      enforce: true,
      derives: "validate(string, regex=^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)?$)",
      doc: "Unique among trigger types; an extension's starts with its name and a dot."

    field :label, String.t(),
      enforce: true,
      translate: true,
      doc: ~s[The kind's name, as a chip and a card show it ("On a schedule").]

    field :summary, String.t(),
      enforce: true,
      translate: true,
      doc: ~s[One sentence on what starts it ("Every hour, every night, or a cron line.").]

    field :settings, module(), doc: "The guarded_struct module of its settings, or nil."

    field :icon, String.t(),
      enforce: true,
      derives: "validate(string, not_empty)",
      doc: "The name of its icon in `MishkaAutomationWeb.Design.Icons`."

    field :started_by, atom(),
      enforce: true,
      derives: "validate(enum=Atom[person::schedule::event::webhook::chat::signal::source])",
      doc: "What a run it starts says started it (`MishkaAutomation.Run`'s `started_by_kind`)."

    field :source, String.t(),
      enforce: true,
      derives: "validate(string, not_empty)",
      doc:
        "Where its signals come from, as the signal log shows it (`schedule`, `webhook`, `cms`)."

    field :example, String.t(),
      enforce: true,
      derives: "validate(string, not_empty)",
      doc: "A short example the Settings page shows on the kind's tile."

    callback :title, [settings :: map()], String.t(),
      doc: ~s[The trigger's title from its settings ("Every day at 02:00").]

    callback :code, [settings :: map(), context :: map()], String.t(),
      doc: """
      What a trigger card shows in its box, for a person to copy: the cron line, the address, the
      event name. `context` holds `:trigger` (the row) and `:host` (the site's host).
      """

    callback :next_at, [settings :: map(), from :: DateTime.t()], DateTime.t() | nil,
      doc:
        "When a trigger of this type fires next after `from`, in UTC; nil when it fires by itself.",
      optional: true
  end
end

defmodule MishkaAutomation.TriggerTypes.Manual do
  @moduledoc "The core trigger type `manual`: a person presses Run now. It never fires by itself."
  use MishkaAutomation.TriggerType,
    key: "manual",
    label: "By hand",
    summary: "Someone presses Run now.",
    icon: "play",
    started_by: :person,
    source: "manual",
    example: "Run now"

  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def title(_settings), do: gettext("By hand")
  @impl true
  def code(_settings, _context), do: gettext("Run now, in the admin")
end

defmodule MishkaAutomation.TriggerTypes.Schedule do
  @moduledoc """
  The core trigger type `schedule`: a cron line in a time zone (`MishkaAutomation.Workflow.Trigger.Schedule`),
  fired by `MishkaAutomation.Trigger`'s `:tick` (`MishkaAutomation.Triggers.Clock`), with what to
  do about the times the server missed (`missed`: `once`, `skip`, `each`).
  """
  use MishkaAutomation.TriggerType,
    key: "schedule",
    label: "On a schedule",
    summary: "Every hour, every night, or a cron line.",
    settings: MishkaAutomation.Workflow.Trigger.Schedule,
    icon: "clock",
    started_by: :schedule,
    source: "schedule",
    example: "0 2 * * *"

  use Gettext, backend: MishkaCmsCore.Gettext

  @weekdays ~w(0 1 2 3 4 5 6 7)

  @impl true
  def title(%{"cron" => cron}) when is_binary(cron),
    do: cron |> String.split(" ", trim: true) |> words(cron)

  def title(_settings), do: gettext("On a schedule")

  defp words(["*", "*", "*", "*", "*"], _cron), do: gettext("Every minute")
  defp words(["*/15", "*", "*", "*", "*"], _cron), do: gettext("Every 15 minutes")
  defp words(["0", "*", "*", "*", "*"], _cron), do: gettext("Every hour")

  defp words([minute, hour, "*", "*", "*"], cron) do
    case clock(hour, minute) do
      nil -> words(:cron, cron)
      at -> gettext("Every day at %{at}", at: at)
    end
  end

  defp words([minute, hour, "*", "*", day], cron) when day in @weekdays do
    case clock(hour, minute) do
      nil -> words(:cron, cron)
      at -> gettext("Every %{day} at %{at}", day: day_name(day), at: at)
    end
  end

  defp words(_fields, cron), do: gettext("On a schedule: %{cron}", cron: cron)

  defp clock(hour, minute) do
    with {h, ""} when h in 0..23 <- Integer.parse(hour),
         {m, ""} when m in 0..59 <- Integer.parse(minute) do
      :io_lib.format("~2..0B:~2..0B", [h, m]) |> to_string()
    else
      _not_one_time -> nil
    end
  end

  defp day_name("1"), do: gettext("Monday")
  defp day_name("2"), do: gettext("Tuesday")
  defp day_name("3"), do: gettext("Wednesday")
  defp day_name("4"), do: gettext("Thursday")
  defp day_name("5"), do: gettext("Friday")
  defp day_name("6"), do: gettext("Saturday")
  defp day_name(_sunday), do: gettext("Sunday")

  @impl true
  def code(%{"cron" => cron} = settings, _context),
    do: "#{cron} · #{Map.get(settings, "timezone") || "Etc/UTC"}"

  def code(_settings, _context), do: ""

  @impl true
  def next_at(%{"cron" => cron} = settings, from),
    do: MishkaAutomation.Triggers.Clock.next(cron, settings["timezone"], from)

  def next_at(_settings, _from), do: nil
end

defmodule MishkaAutomation.TriggerTypes.Webhook do
  @moduledoc """
  The core trigger type `webhook`: another service calls the trigger's own address,
  `/webhooks/automation/<id>/<token>` (`MishkaAutomationWeb.WebhookController`). Its secret is
  made when the trigger is added, sealed on the row, and shown once.
  """
  use MishkaAutomation.TriggerType,
    key: "webhook",
    label: "A webhook",
    summary: "Another service calls an address.",
    settings: MishkaAutomation.Workflow.Trigger.Webhook,
    icon: "link",
    started_by: :webhook,
    source: "webhook",
    example: "/webhooks/automation/<id>/<token>"

  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def title(%{"verify" => "none"}), do: gettext("A webhook, not signed")
  def title(%{"verify" => "address"}), do: gettext("A webhook with a secret address")
  def title(_settings), do: gettext("A signed webhook")

  @impl true
  def code(_settings, %{trigger: %{id: id} = trigger} = context) do
    host = context[:host] || "<site host>"
    "https://#{host}/webhooks/automation/#{id}/#{Map.get(trigger, :secret_hint) || ""}…"
  end

  def code(_settings, _context), do: "/webhooks/automation/<id>/<token>"
end

defmodule MishkaAutomation.TriggerTypes.Event do
  @moduledoc """
  The core trigger type `event`: a CMS event (`MishkaAutomation.Triggers.Events`), such as a post
  being published, when its "Only when" holds (`MishkaAutomation.Triggers.OnlyWhen`).
  """
  use MishkaAutomation.TriggerType,
    key: "event",
    label: "A CMS event",
    summary: "A post is published, an order is paid.",
    settings: MishkaAutomation.Workflow.Trigger.Event,
    icon: "bolt",
    started_by: :event,
    source: "cms",
    example: "blog:blog_post:after_publish"

  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def title(%{"event" => event}) when is_binary(event) do
    case MishkaAutomation.Triggers.Events.fetch(event) do
      {:ok, %{label: label}} -> label
      :error -> event
    end
  end

  def title(_settings), do: gettext("A CMS event")

  @impl true
  def code(%{"event" => event} = settings, _context) do
    case settings["only_when"] do
      when_text when is_binary(when_text) and when_text != "" -> "#{event} · #{when_text}"
      _always -> event
    end
  end

  def code(_settings, _context), do: ""
end

defmodule MishkaAutomation.TriggerTypes.Signal do
  @moduledoc """
  The core trigger type `signal`: a named signal another workflow or an extension sends with
  `MishkaAutomation.Triggers.signal/4` (`MishkaAutomation.signal/4`).
  """
  use MishkaAutomation.TriggerType,
    key: "signal",
    label: "A signal",
    summary: "Another workflow or an extension sends one.",
    settings: MishkaAutomation.Workflow.Trigger.Signal,
    icon: "pulse",
    started_by: :signal,
    source: "signal",
    example: "issue.labeled"

  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def title(%{"name" => name}) when is_binary(name),
    do: gettext("On the signal %{name}", name: name)

  def title(_settings), do: gettext("A signal")
  @impl true
  def code(%{"name" => name}, _context) when is_binary(name), do: name
  def code(_settings, _context), do: ""
end
