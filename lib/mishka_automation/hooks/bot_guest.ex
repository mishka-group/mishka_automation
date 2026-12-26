# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BotGuest do
  @moduledoc """
  What a wake of a bot may use for whoever wrote to it (#59, #22): a plugin on
  `"automation:ai:tool:before_call"`, so the run holds it, whatever the bot's instructions or the message
  say.

    * **A guest** of a chat, with no account of the site, is read nothing that a signed-out visitor of the
      site may not read. No tool of a bot is open to every visitor, so each call is refused with a
      sentence, and the bot answers from its instructions alone.
    * **A person of the site** gets a tool only while they may use it themselves
      (`MishkaAutomation.Bots.Tools.beyond/2`), read again at each call. The bot's own account holds the
      call too, so both must be allowed.

  A call of another run is left as it is, after one read by the run's id.
  """

  use MishkaInstaller.Event.Hook,
    event: "automation:ai:tool:before_call",
    initial: %{priority: 10}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.BotItem
  alias MishkaAutomation.Bots.Tools
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User

  @impl true
  def call(%{run_id: run_id, site_id: site_id, tool: tool} = data)
      when is_binary(run_id) and is_binary(site_id) do
    case run_id |> BotItem.of_run(site_id) |> may(tool) do
      :go -> {:reply, data}
      {:refuse, sentence} -> {:reply, :halt, %{data | decision: {:refuse, sentence}}}
    end
  end

  def call(data), do: {:reply, data}

  defp may(nil, _tool), do: :go

  defp may(%{from_id: id}, tool) when is_binary(id) do
    with {:ok, %User{} = person} <- Ash.get(User, id, authorize?: false, tenant: nil),
         [] <- Tools.beyond([tool], AccessPermissions.with_permissions(person)) do
      :go
    else
      _may_not ->
        {:refuse, gettext("Whoever asked may not use this tool, so it does not run for them.")}
    end
  end

  defp may(%{guest: guest}, _tool) when is_binary(guest),
    do:
      {:refuse,
       gettext("A guest asked, and this tool reads what no visitor of the site may read.")}

  defp may(_the_site, _tool), do: :go
end
