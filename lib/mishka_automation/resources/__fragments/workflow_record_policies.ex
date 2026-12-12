# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WorkflowRecordPolicies do
  @moduledoc """
  Who reads a row that belongs to one `MishkaAutomation.Workflow` (`MishkaAutomation.Version`,
  `MishkaAutomation.LevelChange`): the workflow area opens it, a site user reads only its own
  site's, and reading needs the `viewer` role in the workflow's project
  (`MishkaAutomation.Resources.Checks.ProjectRole`). A master and a person holding all of
  Automation read every one.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  policies do
    policy action_type(:read) do
      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions,
                    permissions: [
                      "admin:dashboard:automation:workflow",
                      "admin:api:automation:workflow"
                    ]}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type(:read) do
      authorize_if MishkaAutomation.Resources.Checks.Master

      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions,
                    permissions: ["admin:dashboard:automation:*", "admin:api:automation:*"]}

      authorize_if {MishkaAutomation.Resources.Checks.ProjectRole,
                    role: :viewer, through: [:workflow]}
    end
  end
end
