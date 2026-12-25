# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubGroupSwitched do
  @moduledoc """
  The change of `MishkaAutomation.ToolChange`'s `:hub_group` (#198, ADR 0028): a built-in MCP
  turned off or on for the changeset's tenant, the site, or for every site (no tenant, a master
  on All sites).

  The line's `tool` is the MCP's `mcp:<key>` and its `kind` `:group_off` or `:group_on`. The
  setting (`MishkaAutomation.Hub.Settings.group_off_key/1`) is written in the line's own
  transaction (`MishkaAutomation.Settings.Store.write/4`) and announced after the commit
  (`MishkaAutomation.Settings.Store.written/4`), so both are kept or neither, and every open hub
  page hears `{:automation_settings, site_id, key}`.

  Refused, with the error on `:group`: a key that is no group in code (an MCP a site made is
  paused instead), a person of one site turning one off on another, and turning off the group
  the site's new keys start on (`MishkaAutomation.Hub.Settings.key_defaults/1`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Evals.AfterChange
  alias MishkaAutomation.Hub.{Catalog, Group}
  alias MishkaAutomation.Hub.Settings, as: HubSettings
  alias MishkaAutomation.Settings.Store
  alias MishkaCmsCore.Activity.Behaviours.UnionSource

  @impl true
  def change(changeset, _opts, context) do
    key = Changeset.get_argument(changeset, :group)
    off = Changeset.get_argument(changeset, :off) == true
    site_id = changeset.to_tenant

    case refusal(context.actor, site_id, key, off) do
      nil ->
        changeset
        |> Changeset.force_change_attributes(%{
          tool: "mcp:" <> key,
          kind: (off && :group_off) || :group_on
        })
        |> Changeset.before_action(&save(&1, context.actor, key, off))
        |> Changeset.after_transaction(&committed(&1, &2, context.actor, {key, off}))

      message ->
        Changeset.add_error(changeset, field: :group, message: message)
    end
  end

  defp refusal(%{site_id: own}, site_id, _key, _off) when is_binary(own) and own != site_id,
    do: gettext("You may turn an MCP off or on only on your own site.")

  defp refusal(_actor, site_id, key, off) do
    case Catalog.group(key) do
      %Group{mcp_id: nil} ->
        if off and HubSettings.key_defaults(site_id).group == key,
          do:
            gettext(
              "New keys start on this MCP, so it stays on. A developer picks another first (the setting automation.hub.key_group)."
            )

      _not_built_in ->
        gettext("There is no built-in MCP of that name.")
    end
  end

  defp save(changeset, actor, key, off) do
    case Store.write(actor, changeset.to_tenant, HubSettings.group_off_key(key), off) do
      {:ok, _off} ->
        changeset

      {:error, _refused} ->
        Changeset.add_error(changeset,
          field: :group,
          message: gettext("You may not turn MCPs off or on here.")
        )
    end
  end

  defp committed(changeset, {:ok, line}, actor, {key, off}) do
    :ok = Store.written(actor, changeset.to_tenant, HubSettings.group_off_key(key), {:ok, off})
    UnionSource.changed(line.site_id)
    :ok = AfterChange.offered(line.site_id)
    {:ok, line}
  end

  defp committed(_changeset, error, _actor, _switch), do: error
end
