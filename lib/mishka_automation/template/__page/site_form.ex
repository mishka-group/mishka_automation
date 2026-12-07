# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Page.SiteForm do
  @moduledoc """
  "Site", the last field of the Pick step of the Templates page's setup (#34), as mishka_gervaz
  declares it: a combobox that searches the active sites by name a page at a time
  (`MishkaAutomationWeb.Pickers.sites/2`). It is restricted to masters, so a site admin, who sets
  a template up on their own site, never sees it.

  It is never saved. A pick is handed to the page as `{:site_picked, SiteForm, site_id}`
  (`MishkaAutomationWeb.Pickers.site_picked/2`, the form's `on_validate` hook, run in the page's
  process), as the Use window's Site field (`MishkaAutomation.Template.Page.UseForm`) hands its
  own, and the page sets the template up on that site.

  The page opens it with `site_id`, the site the setup works in (none yet on All sites), in
  `defaults`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :template_site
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
          required true
          restricted true
          display_field :name
          search_field :name
          mode :search
          load &MishkaAutomationWeb.Pickers.sites/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Site") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the sites by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No site matches") end

            description fn ->
              dgettext("mishka_gervaz", "The workflow is made on this site.")
            end
          end
        end
      end

      hooks do
        on_validate &MishkaAutomationWeb.Pickers.site_picked/2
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
end
