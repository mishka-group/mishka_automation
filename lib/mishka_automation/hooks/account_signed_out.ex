# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.AccountSignedOut do
  @moduledoc """
  Ends a person's agent sign-ins when the CMS signed their account out everywhere, whatever the
  reason, an admin who set them another password included (`MishkaAutomation.Hub.SignIns`). A core
  that does not tell of it yet leaves the plugin unheard.
  """

  use MishkaInstaller.Event.Hook, event: "auth:account:signed_out", initial: %{priority: 60}

  @impl true
  def call(%{user_id: user_id} = data, _meta) do
    :ok = MishkaAutomation.Hub.SignIns.end_all(user_id, why(data[:reason]))
    {:reply, data}
  end

  defp why(reason) when reason in [:password_changed, :first_password, :password_reset],
    do: :password

  defp why(reason) when reason in [:set_by_admin, :password_removed], do: reason
  defp why(_sign_in_closed), do: :signed_out
end
