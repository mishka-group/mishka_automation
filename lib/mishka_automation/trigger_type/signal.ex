# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TriggerType.Signal do
  @moduledoc """
  The core trigger type `signal`: a named signal another workflow or an extension sends with
  `MishkaAutomation.signal/4` (the Trigger's `:signal` action), or one a developer bridged from a
  telemetry event or a PubSub topic (`MishkaAutomation.Triggers.Bridges`).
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
  def asked_by, do: "another workflow, emit, message"

  @impl true
  def gives,
    do: [%{name: "<name>", doc: gettext("Each name of the data the signal was sent with.")}]

  @impl true
  def title(%{"name" => name}) when is_binary(name),
    do: gettext("On the signal {$name}", name: name)

  def title(_settings), do: gettext("A signal")
  @impl true
  def code(%{"name" => name}, _context) when is_binary(name), do: name
  def code(_settings, _context), do: ""
end
