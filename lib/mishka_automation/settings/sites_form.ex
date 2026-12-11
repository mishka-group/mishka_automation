# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.SitesForm do
  @moduledoc """
  A master-only list of sites on Automation's Settings page (ADR 0019), picked by name from a
  search over the active sites, one page at a time (`MishkaAutomationWeb.Pickers.sites/2`), never
  typed as ids. Its `list` names the setting:

    * `"script:<language>"`: the sites that may write workflow code in a script language that is
      not on by default (`MishkaAutomation.ScriptLanguages.sites_key/1`, #127), on the Script
      languages part;
    * `"memory"`: the sites that may run workflows in memory (`MishkaAutomation.Memory.sites_key/0`,
      #142), on the Memory runs part.

  The form is opened with `list` and `site_ids` (the sites named now) in its `defaults`. Saving
  keeps the list for every site as the actor (`MishkaAutomation.Settings.Store.put/4`), so only a
  master may save it; an empty list names no site.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :sites
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :list, :hidden

        field :site_ids, :relation do
          resource MishkaCmsCore.Runtime.Site
          display_field :name
          search_field :name
          mode :search_multi
          load &MishkaAutomationWeb.Pickers.sites/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Sites") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the sites by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No site matches") end
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  @doc """
  The master behind `actor`, as the master of every site, or nil for anyone else. A master with a
  site picked in the top bar is handed to a page as that site's admin
  (`MishkaCmsCore.Accounts.AdminSite.acting/2`); the list is still one for every site, so the form
  is drawn and saved as the master.
  """
  @spec master(map() | nil) :: map() | nil
  def master(actor) do
    case MishkaCmsCore.Accounts.AdminSite.master?(actor) do
      true -> %{actor | site_id: nil}
      false -> nil
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:list, :site_ids]
      manual MishkaAutomation.Settings.SitesForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :list, :string, public?: true
    attribute :site_ids, {:array, :uuid}, public?: true, default: []
  end
end

defmodule MishkaAutomation.Settings.SitesForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Settings.SitesForm`: the list it names, for every site, as a master.
  Anyone else, a list it does not know, or a script language that is on by default or not
  installed, is refused and nothing is saved.
  """
  use Ash.Resource.ManualCreate

  alias MishkaAutomation.{Memory, Plugins, ScriptLanguages}
  alias MishkaAutomation.Settings.Store

  @impl true
  def create(changeset, _opts, %{actor: %{site_id: nil} = actor}) do
    list = Ash.Changeset.get_attribute(changeset, :list)
    ids = changeset |> Ash.Changeset.get_attribute(:site_ids) |> List.wrap() |> Enum.uniq()

    with {:ok, key} <- setting(list),
         {:ok, _saved} <- Store.put(actor, nil, key, ids) do
      {:ok, struct(changeset.resource, %{id: Ash.UUID.generate(), list: list, site_ids: ids})}
    else
      _refused -> {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp setting("memory"), do: {:ok, Memory.sites_key()}

  defp setting("script:" <> key) do
    with {:ok, language} <- ScriptLanguages.fetch(key),
         false <- Plugins.values(language).on_by_default,
         do: {:ok, ScriptLanguages.sites_key(language)}
  end

  defp setting(_list), do: :error
end
