# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.PersonalFile do
  @moduledoc """
  What every file a person asks for shares (`MishkaAutomation.RunExport`,
  `MishkaAutomation.LedgerExport`, `MishkaAutomation.LogExport`): it belongs to a site (nil: a
  master's file of every site) and to its maker; only its maker reads it, a master included, and never a run that acts for them
  (`MishkaAutomation.Resources.Checks.OwnRow`); and
  its jobs' actions (`:engine_read`, `:build`, `:fail`, `:sweep`, those it has) pass only in
  AshOban's own context. Who may ask for one (`:make`) is each resource's own policy.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Resources.Checks.OwnRow

  @engine [:engine_read, :build, :fail, :sweep]

  policies do
    bypass [action(@engine), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(@engine) do
      forbid_if always()
    end

    policy action(:read) do
      authorize_if {OwnRow, by: [:user_id]}
    end
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      public? true
    end

    belongs_to :user, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      allow_nil? false
      public? true
    end
  end
end
