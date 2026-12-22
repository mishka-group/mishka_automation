# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Notifiers.TellHeld do
  @moduledoc """
  A budget set or changed to a cap that is spent already is held at once, and its people hear so
  then (`MishkaAutomation.Spend.Told.set/1`), not at the next call or start. An Ash notifier on
  `MishkaAutomation.Budget`: it runs after the outermost transaction commits. One query a save.
  """

  use Ash.Notifier

  alias Ash.Notifier.Notification
  alias MishkaAutomation.Spend.Told

  @saves [:set, :master_set, :change, :master_change]

  @impl true
  def notify(%Notification{action: %{name: name}, data: budget}) when name in @saves,
    do: Told.set(budget)

  def notify(_notification), do: :ok
end
