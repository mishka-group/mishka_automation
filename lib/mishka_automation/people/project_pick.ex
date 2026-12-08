# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.People.ProjectPick do
  @moduledoc """
  The project select of People (#32, "All projects"), as mishka_gervaz declares it: the projects
  of the site the page reads, searchable and a page at a time, as a long list must be. The page
  hands its choices in `defaults` (`projects`, `{name, id}` pairs, "All projects" first).

  It is never saved. The project picked is handed to the page as `{:people_project, id}`
  (`picked/2`, the form's `on_validate` hook), which keeps it in its address.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :people_project_pick
      end

      source do
        actions do
          create :pick
          read :read
        end

        access :update, false
      end

      fields do
        field :project, :select do
          required true
          mode :search
          page_size 15
          options &MishkaAutomation.People.ProjectPick.options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Project") end
            placeholder fn -> dgettext("mishka_gervaz", "All projects") end
            empty_text fn -> dgettext("mishka_gervaz", "No project matches") end
          end
        end
      end

      hooks do
        on_validate &MishkaAutomation.People.ProjectPick.picked/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :pick do
      description "The project picked; nothing is saved."
      accept [:project]
      manual MishkaAutomation.Resources.Actions.Answer
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :project, :string, public?: true, constraints: [max_length: 80]
  end

  @doc "The choices the page handed in `defaults` (`projects`)."
  @spec options(map()) :: [{String.t(), String.t()}]
  def options(state), do: (Map.get(state, :defaults) || %{}) |> Map.get(:projects, [])

  @doc "The form's `on_validate` hook: the project picked is sent to the page as `{:people_project, id}`."
  @spec picked(map(), map()) :: map()
  def picked(%{"form" => %{"project" => project}} = params, _state) when is_binary(project) do
    send(self(), {:people_project, project})
    params
  end

  def picked(params, _state), do: params
end
