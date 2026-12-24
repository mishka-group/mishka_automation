# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.CodingOfTask do
  @moduledoc """
  What a row that belongs to a coding task shares (`MishkaAutomation.CodingLine`,
  `MishkaAutomation.CodingFile`): its site and task, and who reads it, whoever may read the coding
  agents of that site.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.CodingMachine
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  policies do
    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: CodingMachine.readers()}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :task, MishkaAutomation.CodingTask, allow_nil?: false, public?: true
  end
end
