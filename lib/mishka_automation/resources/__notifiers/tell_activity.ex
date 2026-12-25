# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Notifiers.TellActivity do
  @moduledoc """
  Tells the core's open activity logs that a run started or ended (`MishkaAutomation.Activity.written/1`)
  once its journal line is committed: a log that reads again at once finds the line there.
  """

  use Ash.Notifier

  @impl true
  def notify(%Ash.Notifier.Notification{action: %{type: :create}, data: line}),
    do: MishkaAutomation.Activity.written(line)

  def notify(_notification), do: :ok
end
