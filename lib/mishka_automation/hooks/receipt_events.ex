# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.ReceiptEvents do
  @moduledoc """
  Automation's plugin on its own `"automation:trigger_events"`: the words and the fields of
  `"mishka_automation:receipt:finished"` (`MishkaAutomation.Receipts.Finished`), so a person finds
  "The CMS checked what a tool changed" among the events a workflow may start on. It stands there
  instead of the core's `"agent:receipt:finished"`, which is told again with each stage that arrives
  late and would start a run each time.
  """

  use MishkaInstaller.Event.Hook, event: "automation:trigger_events", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Receipts.Finished

  @impl true
  def call(%{events: events} = data) do
    finished = %{
      key: Finished.event(),
      label: gettext_noop("The CMS checked what a tool changed (a receipt)"),
      fields: Finished.fields(),
      instead_of: ["agent:receipt:finished"],
      words: :ours
    }

    {:reply, %{data | events: events ++ [finished]}}
  end
end
