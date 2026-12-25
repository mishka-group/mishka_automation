# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TriggerType.Manual do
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
  def asked_by, do: "button, start, run now, manual, test"

  @impl true
  def gives,
    do: [
      %{
        name: "<field>",
        doc: gettext("Each value the workflow asks for as it starts, by its name (set_inputs).")
      }
    ]

  @impl true
  def title(_settings), do: gettext("By hand")
  @impl true
  def code(_settings, _context), do: gettext("Run now, in the admin")
end
