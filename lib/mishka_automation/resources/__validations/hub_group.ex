# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubGroup do
  @moduledoc """
  Holds an MCP hub client's or outside server's `group` to a tool group the hub has on the row's
  own site (`MishkaAutomation.Hub.Catalog.group/2`): a group in code, read from nothing, or a live
  MCP the site made (`MishkaAutomation.HubMcp`, one read of its row). A paused MCP takes no new
  key until it is resumed.

  A client of a made MCP must also act as a person who may use it now
  (`MishkaAutomation.Hub.Auth.may_use?/2`: its staff, the people on its list, or everyone the site
  lets in), so a key the door would refuse is never made: one read of the person, and one of the
  list for an MCP of `people`. The person is the client's `user_id`, the `user_id` argument of a
  new key, or its maker.

  An open MCP (`access: :open`, #188 stage 7) takes no key and no sign-in at all: anyone calls it
  with none.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Auth, Caller, Catalog, Group}
  alias MishkaAutomation.HubClient
  alias MishkaCmsCore.Accounts.User

  @impl true
  def validate(changeset, _opts, context) do
    group = Ash.Changeset.get_attribute(changeset, :group)
    site_id = Ash.Changeset.get_attribute(changeset, :site_id) || changeset.tenant

    case is_binary(group) and Catalog.group(site_id, group) do
      %Group{access: :open} ->
        {:error,
         field: :group,
         message: gettext("An MCP open to anyone takes no key: anyone calls it with none.")}

      %Group{} = found ->
        person_may_use(changeset, found, site_id, context)

      _none ->
        {:error, field: :group, message: gettext("The hub has no tool group of this name.")}
    end
  end

  defp person_may_use(
         %{resource: HubClient} = changeset,
         %Group{mcp_id: mcp_id} = group,
         site_id,
         context
       )
       when is_binary(mcp_id) do
    with user_id when is_binary(user_id) <- person_id(changeset, context),
         {:ok, %User{} = user} <-
           Ash.get(User, user_id, load: [permissions: [:name]], authorize?: false, tenant: nil),
         {:ok, caller} <- Caller.builder(%{user: user, site_id: site_id, group: group.key}),
         true <- Auth.may_use?(caller, group) do
      :ok
    else
      _not_allowed ->
        {:error, field: :group, message: gettext("This person may not use this MCP.")}
    end
  end

  defp person_may_use(_changeset, _group, _site_id, _context), do: :ok

  defp person_id(changeset, context) do
    Ash.Changeset.get_attribute(changeset, :user_id) ||
      Ash.Changeset.get_argument(changeset, :user_id) ||
      context |> Map.get(:actor) |> then(&(&1 && Map.get(&1, :id)))
  end
end
