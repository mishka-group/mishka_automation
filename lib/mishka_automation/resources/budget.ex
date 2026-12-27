# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Budget do
  @moduledoc """
  A cap on what one site spends on model, tool and agent calls (#257, #37): for the whole site,
  a project, a workflow, a team of bots or a person (`scope`, with the id of what it is for in
  `scope_id`; none for the site), each month (the default) or each day (`period`). `cap` is in
  US dollars; `warn_at` is the line, in percent of the cap, where the owner is warned (80 unless
  set). `at_limit` says what then happens: `:cheaper` moves a step to its job's cheaper model from
  the warning line on and stops its calls at the cap, `:hold` stops them at the cap, and `:ask`
  stops them there and asks the owner. `per_run` is the most one run may spend under it, and
  `per_loop` how many times a loop may go around (none unless set). `set_by` is who set it last
  and `why` the reason they gave. A site has one budget for each scope and period: a second one for the same
  thing is refused, and the change goes through `:change`.

  The budget gate marks the period it told people of a held budget or one at its line in
  (`held_told_for`, `near_told_for`, `:told`), so they hear of it once a period whatever node
  stopped the call; a change of the budget clears both.

  Budgets overlap: a call counts against its workflow, its project, its team, its person and the
  site, each for the day and the month (`MishkaAutomation.Spend.applies/2`); the budget gate
  (#258) takes the tightest. A person's budget counts the runs they start, the steps on their own
  agent and the runs of the bots they own (`MishkaAutomation.Usage`'s `person_id`).

  ## Who sets and raises one

  Its policies say it, not a page (#37: "a budget is raised by the owner of the level above it"):

    * a master and the site's owner (a person holding all of Automation) set and change any;
    * a workflow's budget is set and raised by a publisher of its project, the owner of the
      level above; the workflow's own owner may lower it or move its warning line, never raise
      it (its cap, what one run may spend or how often a loop may go around);
    * a project's, a team's, a person's and the site's are set and raised by the site's owner;
      a publisher of the project may lower the project's, and a person their own.

  The budget of an archived workflow is neither set nor changed until the workflow is restored
  (`MishkaAutomation.Resources.Validations.WorkflowNotArchived`); it may be removed.

  A refusal says so in a sentence (`MishkaAutomation.Spend.set_refused/2`,
  `MishkaAutomation.Spend.raise_refused/2`). Every one also needs the workflow area of
  Automation, and a site user writes only on their own site (`:set`, `:change`; a master names
  the site with `:master_set` and changes any with `:master_change`).

  ## Events

  Its writes fire the core's resource events (`MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook`):
  `"automation:budget:after_set"`, `"…:after_master_set"`, `"…:after_change"`,
  `"…:after_master_change"` and `"automation:budget:after_save"`. Each write is broadcast on
  `automation:budget:changed` and `automation:budget:<site>:changed`, which the budget rows of
  Trust and budgets follow (gervaz `realtime`).

  ## On Trust and budgets (#267)

  The page's budget rows are a gervaz table (`:trust_budgets`) on `:rows` (a site's, twenty a
  page; a master on All sites reads `:master_rows`, every site's with its site), every budget but
  the site's own, newest first (`MishkaAutomation.Resources.Preparations.BudgetRows`). Each row
  loads `spent` (what it spent in its period, summed from the day lines in the same query, given
  the site's `today` and the month's `first` day) and `name` (its workflow's, project's,
  team's or person's). `:master_get` reads one budget of any site by id, for a master's page.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [
      Ash.Notifier.PubSub,
      MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook,
      MishkaAutomation.Resources.Notifiers.TellHeld
    ],
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes.{CloseCapCard, ReleaseBudgetHeld, TellAgain}
  alias MishkaAutomation.Resources.Checks.{BudgetRaised, Master}
  alias MishkaAutomation.Resources.Validations.WorkflowNotArchived
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @scopes [:site, :project, :workflow, :team, :person]
  @periods [:month, :day]
  @at_limit [:cheaper, :hold, :ask]
  @fields [:cap, :warn_at, :at_limit, :per_run, :per_loop, :why]
  @areas ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]
  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  @doc "What a budget may be for: the site, a project, a workflow, a team of bots or a person."
  @spec scopes() :: [atom()]
  def scopes, do: @scopes

  @doc "How long a budget's cap lasts: a month or a day."
  @spec periods() :: [atom()]
  def periods, do: @periods

  @doc "What happens at a budget's cap: the cheaper model first, a stop, or a question to its owner."
  @spec at_limits() :: [atom()]
  def at_limits, do: @at_limit

  postgres do
    table "mishka_automation_budgets"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :set_by, on_delete: :nilify
      reference :workflow, ignore?: true
      reference :project, ignore?: true
      reference :person, ignore?: true
      reference :team, ignore?: true
    end

    custom_indexes do
      index [:set_by_id], where: "set_by_id IS NOT NULL", all_tenants?: true
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :trust_budgets
        route "/admin/dashboard/automation/trust"
        stream_name :trust_budgets
      end

      source do
        actions do
          read {:master_rows, :rows}
          get {:master_rows, :rows}
        end

        preload do
          master [:site]
        end
      end

      columns do
        column :name do
          static true

          requires [
            :id,
            :scope,
            :scope_id,
            :period,
            :cap,
            :warn_at,
            :held_told_for,
            :site_id,
            :inserted_at
          ]

          label fn -> dgettext("mishka_gervaz", "Budget") end
          render &MishkaAutomationWeb.Trust.Budgets.Cells.name/1
        end

        column :site do
          source {:site, :name}
          label fn -> dgettext("mishka_gervaz", "Site") end

          ui do
            type :site
          end
        end
      end

      filters do
        filter :scope, :text do
          visible false
          apply &MishkaAutomationWeb.Trust.Budgets.Cells.of_scope/3
        end
      end

      row do
        event "budget_open"
        payload fn record -> %{id: record.id} end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:budget"
        events ["changed"]

        visible fn record, user ->
          record.scope != :site and (is_nil(user.site_id) or record.site_id == user.site_id)
        end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50
      end

      url_sync do
        mode :read_only
        params [:filters]
        prefix "bg"
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No budget of this kind"),
                  icon: "coin"

      error_state message: dgettext_noop("mishka_gervaz", "The budgets could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.TrustBudgetRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    read :read do
      description "The budgets of the person's own site: what each is for, its cap, its period and its warning line."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :every_site do
      description "Every site's budgets at once, for what a master on All sites counts (the Overview, the Control room)."
      multitenancy :bypass
      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
    end

    read :rows do
      description "The site's budgets but its own, the newest first, a page at a time, each with what it spent in its period and the name of what it is for: Trust and budgets."
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      prepare MishkaAutomation.Resources.Preparations.BudgetRows
    end

    read :master_rows do
      description "Every site's budgets but their own, the newest first, a page at a time, each with what it spent and what it is for: a master on All sites."
      multitenancy :bypass
      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      prepare MishkaAutomation.Resources.Preparations.BudgetRows
    end

    read :master_get do
      description "Reads one budget of any site by id: a master's form."
      get? true
      multitenancy :bypass
      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
    end

    create :set do
      description "Sets a budget of the person's own site, for one scope and period."
      accept [:scope, :scope_id, :period | @fields]
      validate {TenantContext, require_master: false}
      validate MishkaAutomation.Resources.Validations.BudgetScope
      validate compare(:cap, greater_than: 0), where: [attribute_does_not_equal(:scope, :person)]

      validate {WorkflowNotArchived, of: :budget},
        where: [attribute_equals(:scope, :workflow)],
        before_action?: true

      change relate_actor(:set_by, allow_nil?: true)
    end

    create :master_set do
      description "Sets a budget of the site `site_id`, for one scope and period: a master."
      accept [:site_id, :scope, :scope_id, :period | @fields]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate MishkaAutomation.Resources.Validations.BudgetScope
      validate compare(:cap, greater_than: 0), where: [attribute_does_not_equal(:scope, :person)]

      validate {WorkflowNotArchived, of: :budget},
        where: [attribute_equals(:scope, :workflow)],
        before_action?: true

      change relate_actor(:set_by, allow_nil?: true)
    end

    update :change do
      description "Changes a budget's cap, its warning line, what happens at the cap, or what one run or loop may use."
      require_atomic? false
      accept @fields
      validate {TenantContext, require_master: false}
      validate compare(:cap, greater_than: 0), where: [attribute_does_not_equal(:scope, :person)]

      validate {WorkflowNotArchived, of: :budget},
        where: [attribute_equals(:scope, :workflow)],
        before_action?: true

      change relate_actor(:set_by, allow_nil?: true)
      change TellAgain
      change {CloseCapCard, told: :held_told_for, key: "budget_id"}
      change ReleaseBudgetHeld
    end

    update :master_change do
      description "Changes a budget of any site: a master."
      require_atomic? false
      accept @fields
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate compare(:cap, greater_than: 0), where: [attribute_does_not_equal(:scope, :person)]

      validate {WorkflowNotArchived, of: :budget},
        where: [attribute_equals(:scope, :workflow)],
        before_action?: true

      change relate_actor(:set_by, allow_nil?: true)
      change TellAgain
      change {CloseCapCard, told: :held_told_for, key: "budget_id"}
      change ReleaseBudgetHeld
    end

    destroy :remove do
      description "Deletes a budget of the person's own site: the card that asks for its cap closes, and the runs that wait for room in it go on."
      primary? true
      require_atomic? false
      validate {TenantContext, require_master: false}
      change {CloseCapCard, told: :held_told_for, key: "budget_id"}
      change ReleaseBudgetHeld
    end

    destroy :master_remove do
      description "Deletes a budget of any site, as `:remove` does: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {CloseCapCard, told: :held_told_for, key: "budget_id"}
      change ReleaseBudgetHeld
    end

    update :told do
      description "Marks a budget as told of for its period, held or at its line: the budget gate, once a period."
      accept [:held_told_for, :near_told_for]
    end
  end

  policies do
    bypass [action(:told), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(:told) do
      forbid_if always()
    end

    policy always() do
      authorize_if {AccessPermissions, permissions: @areas}
    end

    policy action_type([:read, :update, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action([:set, :master_set]) do
      error_message &MishkaAutomation.Spend.set_refused/2
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}

      authorize_if expr(
                     scope == :workflow and
                       exists(
                         workflow.project.members,
                         user_id == ^actor(:id) and role == :publisher
                       )
                   )
    end

    # With no budget its calls have no cap: as raising it, never by its own owner.
    policy action([:remove, :master_remove]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}

      authorize_if expr(
                     scope == :workflow and
                       exists(
                         workflow.project.members,
                         user_id == ^actor(:id) and role == :publisher
                       )
                   )
    end

    policy action([:change, :master_change]) do
      error_message &MishkaAutomation.Spend.raise_refused/2
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}

      authorize_if expr(
                     scope == :workflow and
                       exists(
                         workflow.project.members,
                         user_id == ^actor(:id) and role == :publisher
                       )
                   )

      forbid_if BudgetRaised

      authorize_if expr(
                     (scope == :workflow and workflow.owner_id == ^actor(:id)) or
                       (scope == :project and
                          exists(project.members, user_id == ^actor(:id) and role == :publisher)) or
                       (scope == :person and scope_id == ^actor(:id))
                   )
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:budget"

    publish_all :create, [[nil, :site_id], "changed"]
    publish_all :update, [[nil, :site_id], "changed"]
    publish_all :destroy, [[nil, :site_id], "changed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :scope, :atom do
      allow_nil? false
      public? true
      constraints one_of: @scopes
      description "What it is for: the site, a project, a workflow, a team of bots or a person."
    end

    attribute :scope_id, :uuid do
      public? true
      description "The id of the project, workflow, team or person it is for; nil for the site."
    end

    attribute :period, :atom do
      allow_nil? false
      default :month
      public? true
      constraints one_of: @periods
      description "How long its cap lasts: the site's calendar month, or its day."
    end

    attribute :cap, :decimal do
      allow_nil? false
      public? true
      constraints min: 0

      description "The most it may spend in its period, in US dollars. 0 only for a person: they cannot start a run that costs."
    end

    attribute :warn_at, :integer do
      allow_nil? false
      default 80
      public? true
      constraints min: 1, max: 99
      description "Where the owner is warned, in percent of the cap."
    end

    attribute :at_limit, :atom do
      allow_nil? false
      default :cheaper
      public? true
      constraints one_of: @at_limit

      description "What happens when it is reached: its job's cheaper model from the warning line, then a stop; a stop; or a stop and a question to its owner."
    end

    attribute :per_run, :decimal do
      public? true
      constraints greater_than: 0
      description "The most one run may spend under it, in US dollars; nil: no limit of its own."
    end

    attribute :per_loop, :integer do
      public? true
      constraints min: 1, max: 100

      description "How many times a loop of a run may go around under it; nil: no limit of its own."
    end

    attribute :why, :string do
      public? true
      constraints max_length: 120
      description "Why it was set or last changed."
    end

    attribute :held_told_for, :date do
      description "The first day of the period people were last told in that it stopped a call."
    end

    attribute :near_told_for, :date do
      description "The first day of the period people were last told in that it reached its warning line."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :set_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "Who set or changed it last."
    end

    belongs_to :workflow, MishkaAutomation.Workflow do
      source_attribute :scope_id
      define_attribute? false
      public? true
      read_action :read_any
      description "The workflow it is for, when its scope is a workflow."
    end

    belongs_to :project, MishkaAutomation.Project do
      source_attribute :scope_id
      define_attribute? false
      public? true
      read_action :read_any
      description "The project it is for, when its scope is a project."
    end

    belongs_to :team, MishkaAutomation.BotTeam do
      source_attribute :scope_id
      define_attribute? false
      public? true
      description "The team of bots it is for, when its scope is a team."
    end

    belongs_to :person, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      source_attribute :scope_id
      define_attribute? false
      public? true
      read_action :related
      sortable? false
      description "The person it is for, when its scope is a person."
    end
  end

  calculations do
    calculate :spent,
              :decimal,
              expr(
                fragment(
                  "(SELECT COALESCE(SUM(d.cost), 0) FROM mishka_automation_usage_days AS d WHERE d.site_id = ? AND d.day <= (?)::date AND d.day >= (CASE WHEN ? = 'day' THEN (?)::date ELSE (?)::date END) AND (CASE ? WHEN 'site' THEN TRUE WHEN 'workflow' THEN d.workflow_id = ? WHEN 'project' THEN d.project_id = ? WHEN 'team' THEN d.team_id = ? WHEN 'person' THEN d.person_id = ? ELSE FALSE END))",
                  site_id,
                  ^arg(:today),
                  period,
                  ^arg(:today),
                  ^arg(:first),
                  scope,
                  scope_id,
                  scope_id,
                  scope_id,
                  scope_id
                )
              ) do
      argument :today, :date, allow_nil?: false
      argument :first, :date, allow_nil?: false

      description "What it spent in its period up to `today`: that day for a day's budget, from `first` (the month's first day) for a month's. Summed from the day lines in the budgets' own query."
    end

    calculate :unpriced_calls,
              :integer,
              expr(
                fragment(
                  "(SELECT COALESCE(SUM(d.unpriced_calls), 0) FROM mishka_automation_usage_days AS d WHERE d.site_id = ? AND d.day <= (?)::date AND d.day >= (CASE WHEN ? = 'day' THEN (?)::date ELSE (?)::date END) AND (CASE ? WHEN 'site' THEN TRUE WHEN 'workflow' THEN d.workflow_id = ? WHEN 'project' THEN d.project_id = ? WHEN 'team' THEN d.team_id = ? WHEN 'person' THEN d.person_id = ? ELSE FALSE END))",
                  site_id,
                  ^arg(:today),
                  period,
                  ^arg(:today),
                  ^arg(:first),
                  scope,
                  scope_id,
                  scope_id,
                  scope_id,
                  scope_id
                )
              ) do
      argument :today, :date, allow_nil?: false
      argument :first, :date, allow_nil?: false

      description "Its calls in the same days that no full price is known for: its cap cannot count what they cost."
    end

    calculate :waiting_runs,
              :integer,
              expr(
                fragment(
                  "(SELECT COUNT(DISTINCT w.run_id) FROM mishka_automation_waits AS w WHERE w.site_id = ? AND w.held_by_id = ? AND w.state = 'open' AND w.purpose = 'budget')",
                  site_id,
                  id
                )
              ) do
      description "How many runs wait at a step for room in it (`MishkaAutomation.Resources.Fragments.WaitBudget`), counted in the budgets' own query."
    end

    calculate :name,
              :string,
              expr(
                cond do
                  scope == :workflow -> workflow.name
                  scope == :project -> project.name
                  scope == :team -> team.name
                  scope == :person -> type(person.email, :string)
                  true -> nil
                end
              ) do
      description "The name of what it is for: its workflow's, project's or team's, its person's address; nil for the site."
    end
  end

  identities do
    identity :one_per_scope, [:scope, :scope_id, :period], nils_distinct?: false
  end
end
