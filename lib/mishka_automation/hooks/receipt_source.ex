# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.ReceiptSource do
  @moduledoc """
  Automation's plugin on `"automation:event:write"` (`MishkaAutomation.Run.LogSources`): the saved
  receipts (`MishkaAutomation.Receipt`) as the source "Receipts" of the Control room's log. Stopped
  in the installer, the log has no Receipts chip; the receipts are still saved.
  """

  use MishkaInstaller.Event.Hook, event: "automation:event:write", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def call(%{sources: sources} = data) do
    source = %{
      key: :receipt,
      label: gettext("Receipts"),
      word: gettext("Receipt"),
      icon: "checkc"
    }

    {:reply, %{data | sources: sources ++ [source]}}
  end
end
