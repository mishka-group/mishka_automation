# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.ProjectMemberAdmin do
  @moduledoc """
  "Change the role" of one person in a project, drawn by a project's People
  (`MishkaAutomationWeb.Projects.People`) under that person: their role, as the four cards that say
  what each allows. It edits the member through `:change_role`, as the person on the page, so the
  member's own policies decide. People are added many at once by `MishkaAutomation.Project.PeopleForm`.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :project_member
      end

      source do
        actions do
          create {:master_add, :add}
          update {:master_change_role, :change_role}
          read {:master_get, :read}
        end

        access :create, false
      end

      fields do
        field :role, :choice_cards do
          required true
          options &MishkaAutomation.Project.PeopleForm.role_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Their role in this project") end
          end
        end
      end

      submit do
        update do
          label fn -> dgettext("mishka_gervaz", "Save the role") end
          loading_label fn -> dgettext("mishka_gervaz", "Saving…") end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
