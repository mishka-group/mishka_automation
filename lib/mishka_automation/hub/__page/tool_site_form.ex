# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Page.ToolSiteForm do
  @moduledoc """
  "Site" on the page of an outside server's tool that several sites have, as mishka_gervaz declares
  it: a master on All sites picks which one's to open. It searches, a page at a time, the active
  sites with a server of the tool's prefix and no other (`sites/2`).

  It is never saved. A pick is handed to the page as `{:site_picked, ToolSiteForm, site_id}`
  (`MishkaAutomationWeb.Pickers.site_picked/2`). The page opens it with `prefix` in `defaults`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource, AshLua.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.HubServer

  require Ash.Query

  mishka_gervaz do
    form do
      identity do
        name :hub_tool_site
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
          load &__MODULE__.sites/2
          required true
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

  @doc "The picker's sites: the active ones with a server of the form's `prefix` that is not removed."
  @spec sites(Ash.Query.t(), map()) :: Ash.Query.t()
  def sites(query, %{defaults: %{prefix: prefix}} = state) do
    query
    |> MishkaAutomationWeb.Pickers.sites(state)
    |> Ash.Query.filter(
      exists(HubServer, site_id == parent(id) and prefix == ^prefix and is_nil(removed_at))
    )
  end
end
