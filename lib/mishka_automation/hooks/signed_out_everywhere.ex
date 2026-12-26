# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.SignedOutEverywhere do
  @moduledoc """
  Ends a person's agent sign-ins when their site closed its sign-in and signed them out everywhere
  (`MishkaCmsCore.Accounts.AuthGate.sign_out/2`, `MishkaAutomation.Hub.SignIns`).
  """

  use MishkaInstaller.Event.Hook, event: "auth:gate:signed_out", initial: %{priority: 60}

  @impl true
  def call(%{user_id: user_id} = data, _meta) do
    :ok = MishkaAutomation.Hub.SignIns.end_all(user_id, :signed_out)
    {:reply, data}
  end
end
