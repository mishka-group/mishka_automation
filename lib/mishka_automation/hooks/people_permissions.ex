# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.PeoplePermissions do
  @moduledoc """
  Tells People (#32) and one person (#62) when an account of their site is written, so a CMS
  permission given or taken (on the CMS's Users page, or by People itself through
  `MishkaAutomation.People.CmsAccess`) moves who has access, who holds all of Automation and who
  may answer, with no reload. A plain mishka_installer plugin on the core's
  `cms_core:user:after_save` (`MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook.save_event_name/1`),
  which every create and update of an account fires after its transaction, `:add_permission`,
  `:remove_permission`, `:assign_permissions` and `:tenant_update` included.

  It broadcasts `"changed"` with `%{user_id:}` (a `Phoenix.Socket.Broadcast` on `MishkaCmsCore.PubSub`) on `MishkaAutomation.Topics.people/1` of the
  account's site; a master's account (no site) is a master of every site whatever they hold, so
  its change moves nothing People shows and is not broadcast. Registered in
  `MishkaAutomation.Application`.

  The waiting MCP hub cards that act as the account end when it may use the hub no more
  (`MishkaAutomation.Hub.AskedCard.person_gone/2`). A master always may, so theirs are not read.
  """

  alias MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook

  use MishkaInstaller.Event.Hook,
    event: PluginHook.save_event_name(MishkaCmsCore.Accounts.User),
    initial: %{priority: 60}

  @impl true
  def call(%{site_id: site_id, id: id} = user, meta) when is_binary(site_id) do
    for topic <- MishkaAutomation.Topics.people(site_id) do
      message = %Phoenix.Socket.Broadcast{topic: topic, event: "changed", payload: %{user_id: id}}
      Phoenix.PubSub.broadcast(MishkaCmsCore.PubSub, topic, message)
    end

    :ok = MishkaAutomation.Hub.AskedCard.person_gone(id, meta[:actor])
    {:reply, user}
  end

  def call(user, _meta), do: {:reply, user}
end
