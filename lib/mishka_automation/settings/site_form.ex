# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.SiteForm do
  @moduledoc """
  "Settings for", the site switcher of the Settings page (#31), as mishka_gervaz declares it: a
  combobox that searches the active sites by name (`MishkaAutomationWeb.Pickers.sites/2`), All
  sites first. Only a master is given it.

  It is never saved. A pick is handed to the page as `{:settings_site, chosen}` (`picked/2`, the
  form's `on_validate` hook, run in the page's process): a site's id, or
  `MishkaCmsCore.Accounts.AdminSite.all/0` for All sites. The page keeps it as the master's pick.

  The page opens it with `site_id`, the site the page shows (none on All sites), in `defaults`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaCmsCore.Accounts.AdminSite

  mishka_gervaz do
    form do
      identity do
        name :settings_site
      end

      source do
        actions do
          create :choose
          read :read
        end

        access :update, false
      end

      fields do
        field :site_id, :relation do
          resource MishkaCmsCore.Runtime.Site
          display_field :name
          search_field :name
          mode :search
          load &MishkaAutomationWeb.Pickers.sites/2
          include_nil fn -> dgettext("mishka_gervaz", "All sites") end

          ui do
            label &SiteField.label/0
            placeholder fn -> dgettext("mishka_gervaz", "All sites") end
            empty_text fn -> dgettext("mishka_gervaz", "No site matches") end
          end
        end
      end

      hooks do
        on_validate &MishkaAutomation.Settings.SiteForm.picked/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :choose do
      description "The site picked; nothing is saved."
      accept [:site_id]
      manual MishkaAutomation.Resources.Actions.Answer
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true
  end

  @doc """
  The form's `on_validate` hook: a pick of the site is sent to the page as
  `{:settings_site, chosen}`, a site's id or `AdminSite.all/0` for All sites. The params stay as
  they are.
  """
  @spec picked(map(), map()) :: map()
  def picked(%{"_target" => ["form", "site_id"]} = params, _state) do
    chosen =
      case get_in(params, ["form", "site_id"]) do
        site_id when is_binary(site_id) and site_id not in ["", "__nil__"] -> site_id
        _all -> AdminSite.all()
      end

    send(self(), {:settings_site, chosen})
    params
  end

  def picked(params, _state), do: params
end
