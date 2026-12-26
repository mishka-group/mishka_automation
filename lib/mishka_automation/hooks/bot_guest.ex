# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BotGuest do
  @moduledoc """
  What a wake of a bot may do for whoever wrote to it (#59, #22): a plugin on
  `"automation:ai:tool:before_call"`, so the run holds it, whatever the bot's instructions or the message
  say.

    * **A guest** of a chat, with no account of the site, gets only what a signed-out visitor may read
      (`MishkaAutomation.Bots.Guests`): every other call is refused with a sentence.
    * **A person of the site** gets a tool only while they may use it themselves
      (`MishkaAutomation.Bots.Tools.may_use?/2`), read again at each call. The bot's own account holds the
      call too, so both must be allowed.
    * **What a chat asked for asks first** before it changes anything, whatever the bot's policy says: a chat's
      message is easy to send in another's name. So does what a workflow gave a team when a stranger's words started
      it (`MishkaAutomation.Bots.Errand`).

  A call of another run is left as it is, after one read by the run's id.
  """

  use MishkaInstaller.Event.Hook,
    event: "automation:ai:tool:before_call",
    initial: %{priority: 10}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.BotItem
  alias MishkaAutomation.Bots.{Guests, Tools}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User

  @impl true
  def call(%{run_id: run_id, site_id: site_id, tool: name} = data)
      when is_binary(run_id) and is_binary(site_id) do
    with %BotItem{} = item <- BotItem.of_run(run_id, site_id),
         tool = Tools.named(name, site_id),
         :go <- may(item, tool) do
      {:reply, asked(data, item, tool)}
    else
      nil -> {:reply, data}
      {:refuse, sentence} -> {:reply, :halt, %{data | decision: {:refuse, sentence}}}
    end
  end

  def call(data), do: {:reply, data}

  defp may(%{from_id: id}, tool) when is_binary(id) do
    with {:ok, %User{} = person} <- Ash.get(User, id, authorize?: false, tenant: nil),
         true <- Tools.may_use?(tool, AccessPermissions.with_permissions(person)) do
      :go
    else
      _may_not ->
        {:refuse, gettext("Whoever asked may not use this tool, so it does not run for them.")}
    end
  end

  defp may(%{guest: guest}, tool) when is_binary(guest) do
    case tool && Guests.may?(tool) do
      true ->
        :go

      _more_than_a_visitor ->
        {:refuse,
         gettext("A guest asked, and this tool does more than a visitor of the site may.")}
    end
  end

  defp may(_the_site, _tool), do: :go

  defp asked(data, item, tool) do
    case chat?(item) and not match?(%{risk: :read}, tool) do
      true -> %{data | decision: :ask}
      false -> data
    end
  end

  defp chat?(%{outside: true}), do: true
  defp chat?(%{room: room, guest: guest}), do: is_binary(room) or is_binary(guest)
end
