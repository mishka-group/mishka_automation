# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.ScriptSitesForm do
  @moduledoc """
  "Sites that may write <language>" on the Script languages part of the Settings page (#127): the
  sites a master lets write workflow code in a script language that is not on by default
  (`MishkaAutomation.ScriptLanguages.sites_key/1`), picked by name from a search over the active
  sites, one page at a time (`MishkaAutomationWeb.Pickers.sites/2`), never typed as ids.

  The form is opened with `language` (the language's key) and `site_ids` (the sites named now) in
  its `defaults`. Saving keeps the list for every site as the actor
  (`MishkaAutomation.Settings.Store.put/4`), so only a master may save it; an empty list lets no
  site write the language.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :script_sites
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :language, :hidden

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

  actions do
    defaults [:read]

    create :save do
      accept [:language, :site_ids]
      manual MishkaAutomation.Settings.ScriptSitesForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :language, :string, public?: true
    attribute :site_ids, {:array, :uuid}, public?: true, default: []
  end
end

defmodule MishkaAutomation.Settings.ScriptSitesForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Settings.ScriptSitesForm`: the sites that may write the language, for
  every site, as a master. Anyone else, or a language that is on by default or not installed, is
  refused and nothing is saved.
  """
  use Ash.Resource.ManualCreate

  alias MishkaAutomation.{Plugins, ScriptLanguages}
  alias MishkaAutomation.Settings.Store

  @impl true
  def create(changeset, _opts, %{actor: %{site_id: nil} = actor}) do
    key = Ash.Changeset.get_attribute(changeset, :language)
    ids = changeset |> Ash.Changeset.get_attribute(:site_ids) |> List.wrap() |> Enum.uniq()

    with {:ok, language} <- ScriptLanguages.fetch(key),
         false <- Plugins.values(language).on_by_default,
         {:ok, _saved} <- Store.put(actor, nil, ScriptLanguages.sites_key(language), ids) do
      {:ok, struct(changeset.resource, %{id: Ash.UUID.generate(), language: key, site_ids: ids})}
    else
      _refused -> {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}
end
