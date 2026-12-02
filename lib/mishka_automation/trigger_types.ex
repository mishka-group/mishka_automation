# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TriggerTypes.Manual do
  @moduledoc "The core trigger type `manual`: a person presses Run now. It never fires by itself."
  @behaviour MishkaAutomation.TriggerType
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "manual"
  @impl true
  def label, do: gettext("By hand")
  @impl true
  def summary, do: gettext("Someone presses Run now.")
  @impl true
  def settings, do: nil
  @impl true
  def icon, do: "play"
  @impl true
  def started_by, do: :person
  @impl true
  def source, do: "manual"
  @impl true
  def example, do: "Run now"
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
  @behaviour MishkaAutomation.TriggerType
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "schedule"
  @impl true
  def label, do: gettext("On a schedule")
  @impl true
  def summary, do: gettext("Every hour, every night, or a cron line.")
  @impl true
  def settings, do: MishkaAutomation.Workflow.Trigger.Schedule
  @impl true
  def icon, do: "clock"
  @impl true
  def started_by, do: :schedule
  @impl true
  def source, do: "schedule"
  @impl true
  def example, do: "0 2 * * *"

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
  @behaviour MishkaAutomation.TriggerType
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "webhook"
  @impl true
  def label, do: gettext("A webhook")
  @impl true
  def summary, do: gettext("Another service calls an address.")
  @impl true
  def settings, do: MishkaAutomation.Workflow.Trigger.Webhook
  @impl true
  def icon, do: "link"
  @impl true
  def started_by, do: :webhook
  @impl true
  def source, do: "webhook"
  @impl true
  def example, do: "/webhooks/automation/<id>/<token>"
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
  @behaviour MishkaAutomation.TriggerType
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "event"
  @impl true
  def label, do: gettext("A CMS event")
  @impl true
  def summary, do: gettext("A post is published, an order is paid.")
  @impl true
  def settings, do: MishkaAutomation.Workflow.Trigger.Event
  @impl true
  def icon, do: "bolt"
  @impl true
  def started_by, do: :event
  @impl true
  def source, do: "cms"
  @impl true
  def example, do: "blog:blog_post:after_publish"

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
  @behaviour MishkaAutomation.TriggerType
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "signal"
  @impl true
  def label, do: gettext("A signal")
  @impl true
  def summary, do: gettext("Another workflow or an extension sends one.")
  @impl true
  def settings, do: MishkaAutomation.Workflow.Trigger.Signal
  @impl true
  def icon, do: "pulse"
  @impl true
  def started_by, do: :signal
  @impl true
  def source, do: "signal"
  @impl true
  def example, do: "issue.labeled"
  @impl true
  def title(%{"name" => name}) when is_binary(name),
    do: gettext("On the signal %{name}", name: name)

  def title(_settings), do: gettext("A signal")
  @impl true
  def code(%{"name" => name}, _context) when is_binary(name), do: name
  def code(_settings, _context), do: ""
end
