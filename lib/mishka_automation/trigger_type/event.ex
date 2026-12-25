# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TriggerType.Event do
  @moduledoc """
  The core trigger type `event`: a CMS event (`MishkaAutomation.Triggers.Events`), any event the
  core or an installed extension fires, when its "Only when" holds
  (`MishkaAutomation.Triggers.OnlyWhen`). Its title is the event's label.
  """
  use MishkaAutomation.TriggerType,
    key: "event",
    label: "A CMS event",
    summary: "A post is published, an order is paid.",
    settings: MishkaAutomation.Workflow.Trigger.Event,
    icon: "bolt",
    started_by: :event,
    source: "cms",
    example: "cms_core:media:any_create"

  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def asked_by, do: "hook, when a record is made, created, updated, published, form"

  @impl true
  def gives,
    do: [
      %{
        name: "<field>",
        doc: gettext("Each field the event hands, such as a record's id and title.")
      }
    ]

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
