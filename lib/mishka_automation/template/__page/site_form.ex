# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Page.SiteForm do
  @moduledoc """
  "Site", the last field of the Pick step of the Templates page's setup (#34), as mishka_gervaz
  declares it: the CMS's Site field, a combobox that searches the sites by name. It is restricted
  to masters on All sites, so a site admin, or a master with one site picked in the top bar, who
  sets a template up on that site, never sees it.

  It is never saved. A pick is handed to the page as `{:site_picked, SiteForm, site_id}`
  (`MishkaAutomationWeb.Pickers.site_picked/2`, the form's `on_validate` hook, run in the page's
  process), as the Use window's Site field (`MishkaAutomation.Template.Page.UseForm`) hands its
  own, and the page sets the template up on that site.

  The page opens it with `site_id`, the site picked so far (none until the master picks one), in
  `defaults`.

  A Lua script never reaches it (`AshLua.Resource`, `expose? false`).
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource, AshLua.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField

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
          display_field :name
          search_field :name
          mode :search
          required true
          restricted true
          show_on :create

          ui do
            label &SiteField.label/0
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

  lua do
    expose? false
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
