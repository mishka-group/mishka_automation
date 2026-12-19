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
  new key, or its maker. The refusal stands under "It acts as" (`user_id`), since the person is
  what to change, and names the cause and the way out (`refused/3`); the key form shows it as soon
  as a person is picked, before any save.

  An open MCP (`access: :open`, #188 stage 7) takes no key and no sign-in at all: anyone calls it
  with none.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Auth, Caller, Catalog, Group}
  alias MishkaAutomation.{HubClient, People}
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

  defp person_may_use(%{resource: HubClient} = changeset, %Group{} = group, site_id, context) do
    case refusal_for(group, site_id, person_id(changeset, context)) do
      nil -> :ok
      message -> {:error, field: :user_id, message: message}
    end
  end

  defp person_may_use(_changeset, _group, _site_id, _context), do: :ok

  @doc """
  Why the person `user_id` may not hold a key on the MCP `group` that `site_id` made, as the
  sentence the key form shows (`refused/3`), or nil when they may, or when `group` is not one the
  site made. One read of the person, and one of the list for an MCP of `people`. The key form asks
  it as a person or an MCP is picked (`MishkaAutomationWeb.Hub.KeyWindow.person_picked/2`), and
  every save through this validation.
  """
  @spec refusal_for(Group.t() | nil, String.t() | nil, String.t() | nil) :: String.t() | nil
  def refusal_for(%Group{mcp_id: mcp_id} = group, site_id, user_id)
      when is_binary(mcp_id) and is_binary(user_id) do
    with {:ok, %User{} = user} <-
           Ash.get(User, user_id, load: [permissions: [:name]], authorize?: false, tenant: nil),
         {:ok, caller} <- Caller.builder(%{user: user, site_id: site_id, group: group.key}),
         reason when not is_nil(reason) <- Auth.refusal(caller, group) do
      refused(reason, People.display(user), group.label)
    else
      nil -> nil
      _gone -> gettext("This person may not use this MCP.")
    end
  end

  def refusal_for(%Group{mcp_id: mcp_id}, _site_id, _nobody) when is_binary(mcp_id),
    do: gettext("This person may not use this MCP.")

  def refusal_for(_group, _site_id, _user_id), do: nil

  @doc """
  What the key form says when `person` may not use the MCP `mcp` (its name), by the cause
  `MishkaAutomation.Hub.Auth.refusal/2` gives: the cause and the way out.
  """
  @spec refused(atom(), String.t(), String.t()) :: String.t()
  def refused(:not_staff, person, mcp) do
    gettext(
      "{$mcp} is for staff; {$person} is not staff. Pick a person who is, or change {$mcp}'s access.",
      mcp: mcp,
      person: person
    )
  end

  def refused(:not_listed, person, mcp) do
    gettext("{$person} is not on {$mcp}'s People list. Add them on its People tab.",
      mcp: mcp,
      person: person
    )
  end

  def refused(:site_users_off, person, mcp) do
    gettext(
      "{$person} is not staff, and this site does not let its users into {$mcp}. Pick a person who is staff, or turn on \"Site users may connect agents\" in the hub's settings.",
      mcp: mcp,
      person: person
    )
  end

  def refused(_reason, _person, _mcp), do: gettext("This person may not use this MCP.")

  defp person_id(changeset, context) do
    Ash.Changeset.get_attribute(changeset, :user_id) ||
      Ash.Changeset.get_argument(changeset, :user_id) ||
      context |> Map.get(:actor) |> then(&(&1 && Map.get(&1, :id)))
  end
end
