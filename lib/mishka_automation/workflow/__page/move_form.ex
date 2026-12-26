# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Page.MoveForm do
  @moduledoc """
  "Move <n> workflows to a project", a bulk action of the Workflows page (#28), as mishka_gervaz
  declares it: the project, picked in a combobox that searches the projects of the workflows' site
  the person may make a workflow in (`MishkaAutomationWeb.Pickers.projects/2`). It holds and moves
  nothing itself: `:choose` checks the answer, and the page moves each picked workflow through its
  `:move`, as the person, and says how many.

  The page opens it with `defaults`: `site_id`, the site of the picked workflows (none when they
  are of several sites, so nothing is offered).
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :move_many
      end

      source do
        actions do
          create :choose
          read :read
        end

        access :update, false
      end

      fields do
        field :project_id, :relation do
          required true
          resource MishkaAutomation.Project
          display_field &MishkaAutomationWeb.Pickers.project_label/2
          search_field :name
          mode :search
          load_action :pick
          load &MishkaAutomationWeb.Pickers.projects/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Project") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the projects by name") end

            empty_text fn ->
              dgettext("mishka_gervaz", "No project of yours matches")
            end
          end
        end
      end

      layout do
        notice :access do
          position :form_bottom
          type :warning

          content fn ->
            dgettext(
              "mishka_gervaz",
              "People who have a role only in the old project lose access to these workflows."
            )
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

    create :choose do
      description "Checks the project to move to; nothing is saved."
      accept [:project_id]

      validate present(:project_id),
        message: dgettext_noop("mishka_gervaz", "Choose the project.")

      manual MishkaAutomation.Resources.Actions.Answer
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :project_id, :uuid, public?: true
  end
end
