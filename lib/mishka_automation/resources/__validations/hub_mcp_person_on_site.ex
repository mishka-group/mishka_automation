# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubMcpPersonOnSite do
  @moduledoc """
  Holds a `MishkaAutomation.HubMcpPerson` to its own site and to a list that counts: its MCP is
  one the row's site made, of `access: :people` (on an MCP of staff, of everyone or open to anyone
  a list changes nothing, so it is refused), and its person belongs to that site (a master needs
  no list: a master always may). Two reads, by id: the MCP's access in the site's tenant and the
  person.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.HubMcp
  alias MishkaCmsCore.Accounts.User

  @impl true
  def validate(changeset, _opts, _context) do
    site_id = changeset.tenant || Ash.Changeset.get_attribute(changeset, :site_id)
    mcp_id = Ash.Changeset.get_attribute(changeset, :mcp_id)
    user_id = Ash.Changeset.get_attribute(changeset, :user_id)

    access = is_binary(site_id) && access_of(mcp_id, site_id)

    cond do
      access in [nil, false] ->
        {:error, field: :mcp_id, message: gettext("This site has no such MCP.")}

      access != :people ->
        {:error,
         field: :mcp_id,
         message:
           gettext(
             "Only an MCP of the people you list takes a list. Pick one, or change who may use this one."
           )}

      not person_of?(user_id, site_id) ->
        {:error, field: :user_id, message: gettext("Pick a person of this site.")}

      true ->
        :ok
    end
  end

  defp access_of(mcp_id, site_id) when is_binary(mcp_id) do
    HubMcp
    |> Ash.Query.filter(id == ^mcp_id)
    |> Ash.Query.select([:id, :access])
    |> Ash.read_one(authorize?: false, tenant: site_id)
    |> case do
      {:ok, %HubMcp{access: access}} -> access
      _none -> nil
    end
  end

  defp access_of(_mcp_id, _site_id), do: nil

  defp person_of?(user_id, site_id) when is_binary(user_id) do
    match?({:ok, %{site_id: ^site_id}}, Ash.get(User, user_id, authorize?: false, tenant: nil))
  end

  defp person_of?(_user_id, _site_id), do: false
end
