# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WorkflowBot do
  @moduledoc """
  The workflow a bot runs as (#59, `MishkaAutomation.Bots.Body`): one for each bot, with one Agent step,
  published anew each time the bot changes. So a wake is a run like any other, with its version, its
  limits, its budgets, its log and its page.

  It is Automation's own. Only the system makes and changes it (`:create_for_bot`, `:keep_for_bot`), a
  person changes the bot. Only its level goes up through it: who answers its request to go up raises it, and the bot
  follows (`MishkaAutomation.Bots.Levels`). No role in a project reaches it (`MishkaAutomation.Resources.Checks.ProjectRole`):
  what a bot was asked is read by a master and by whoever holds all of Automation, else on the page
  of the bot. `listed` keeps it, and a try, out of every list, count and picker of workflows.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Resources.Changes
  alias MishkaAutomation.Resources.Checks.Master
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @raised [:raise_level, :master_raise_level, :undo_raise, :master_undo_raise]
  @kept [:name, :level, :owner_id, :max_parallel_runs]

  actions do
    create :create_for_bot do
      description "Makes the workflow a new bot runs as, in the site's oldest project."
      accept [:bot_id | @kept]
      argument :draft, :map, allow_nil?: false
      argument :project_id, :uuid
      validate {TenantContext, require_master: false}
      change {Changes.AskDraft, try: false}
      change Changes.StartDraft
    end

    update :keep_for_bot do
      description "Carries a change of the bot to the workflow it runs as; its next version uses it."
      require_atomic? false
      accept @kept
      argument :draft, :map, allow_nil?: false
      validate {TenantContext, require_master: false}
      change {Changes.SaveDraft, level: :given}
      change atomic_update(:draft_revision, expr(draft_revision + 1))
    end
  end

  policies do
    policy action([:create_for_bot, :keep_for_bot]) do
      forbid_if always()
    end

    # Automation's own writes ask no policy; a person changes the bot, not the workflow under it.
    policy action_type([:update, :destroy]) do
      authorize_if expr(is_nil(bot_id))
      authorize_if action(@raised)
    end

    # A level card of a bot raises it, by a master or the site's owner alone.
    policy action(@raised) do
      authorize_if expr(is_nil(bot_id))
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
    end
  end

  relationships do
    belongs_to :bot, MishkaAutomation.Bot do
      public? true
      description "The bot that runs as it; nil for a workflow a person made."
    end
  end

  calculations do
    calculate :listed, :boolean, expr(template_try == false and is_nil(bot_id)) do
      public? true

      description "Whether it is a workflow of the site's people: not a try, and not the one a bot runs as."
    end
  end
end
