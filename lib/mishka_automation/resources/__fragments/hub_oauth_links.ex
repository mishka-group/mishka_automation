# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.HubOAuthLinks do
  @moduledoc """
  Whose a sign-in row of the MCP hub is (`MishkaAutomation.HubOAuthCode`, `HubOAuthConsent`,
  `HubOAuthToken`): its site, the person and the agent.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :user, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      define_attribute? false
      public? true
    end

    belongs_to :client, MishkaAutomation.HubOAuthClient do
      define_attribute? false
      public? true
    end
  end
end
