# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubGroup do
  @moduledoc """
  Holds an MCP hub client's or outside server's `group` to a tool group the hub has on the row's
  own site (`MishkaAutomation.Hub.Catalog.group/2`): a group in code, read from nothing, or a live
  MCP the site made (`MishkaAutomation.HubMcp`, one read of its row). A paused MCP takes no new
  key until it is resumed.

  A client must also act as a person who may use the MCP now, built in or made
  (`MishkaAutomation.Hub.Auth.may_use?/2`: its staff, the people on its list, or everyone the site
  lets in), so a key the door would refuse is never made: one read of the person, and one of the
  list for an MCP of `people`. The person is the client's `user_id`, the `user_id` argument of a
  new key, or its maker. The refusal names the cause and the way out (`refused/3`): under "It acts
  as" (`user_id`) of a new key, since the person is what to change, and under the MCP (`group`) of
  one that is there, whose person stays. The key form shows it as soon as a person is picked,
  before any save.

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
      message -> {:error, field: asked_at(changeset), message: message}
    end
  end

  defp person_may_use(_changeset, _group, _site_id, _context), do: :ok

  # A key's person never changes, so "Change what it may call" shows the cause under its MCP.
  defp asked_at(%{action_type: :update}), do: :group
  defp asked_at(_new), do: :user_id

  @doc """
  Why the person `user_id` may not hold a key on the MCP `group` of `site_id`, as the sentence the
  key form shows (`refused/3`), or nil when they may, or when there is no such MCP. One read of the
  person, and one of the list for an MCP of `people`. This validation asks it on every change and
  save, and the key form for the maker while nobody is picked
  (`MishkaAutomationWeb.Hub.KeyWindow.person_picked/2`).
  """
  @spec refusal_for(Group.t() | nil, String.t() | nil, String.t() | nil) :: String.t() | nil
  def refusal_for(%Group{} = group, site_id, user_id) when is_binary(user_id) do
    with {:ok, %User{} = user} <-
           Ash.get(User, user_id, load: [permissions: [:name]], authorize?: false, tenant: nil),
         {:ok, caller} <- Caller.builder(%{user: user, site_id: site_id, group: group.key}),
         reason when not is_nil(reason) <- Auth.refusal(caller, group) do
      reason |> on_mcp(group) |> refused(People.display(user), group.label)
    else
      nil -> nil
      _gone -> gettext("This person may not use this MCP.")
    end
  end

  def refusal_for(%Group{}, _site_id, _nobody),
    do: gettext("This person may not use this MCP.")

  def refusal_for(_none, _site_id, _user_id), do: nil

  # A built-in MCP's access is not the site's to change, so its way out is another MCP.
  defp on_mcp(:not_staff, %Group{mcp_id: nil}), do: :not_staff_built_in
  defp on_mcp(reason, _group), do: reason

  @doc """
  What the key form says when `person` may not use the MCP `mcp` (its name), by the cause
  `MishkaAutomation.Hub.Auth.refusal/2` gives (`:not_staff_built_in` for `:not_staff` on an MCP
  that is built in): the cause and the way out.
  """
  @spec refused(atom(), String.t(), String.t()) :: String.t()
  def refused(:not_staff, person, mcp) do
    gettext(
      "{$mcp} is for staff; {$person} is not staff. Pick a person who is, or change {$mcp}'s access.",
      mcp: mcp,
      person: person
    )
  end

  def refused(:not_staff_built_in, person, mcp) do
    gettext(
      "{$mcp} is for staff; {$person} is not staff. Pick a person who is, or an MCP that lets {$person} in.",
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
