# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WorkflowTemplate do
  @moduledoc """
  A `MishkaAutomation.Workflow` made from a template (#34, `MishkaAutomation.Template`):

    * `:create_from_template` (a site's) and `:master_create_from_template` (a master's, on the
      site `site_id`) make the draft from a template's key and the answers to its questions, at level 1,
      or 2 when its own approval asks before anything changes
      (`MishkaAutomation.Resources.Changes.FromTemplate`), named as given or as the
      template, in the project given, else
      the project named like the template's group, else the one the person's new workflows start in.
      `template_key` keeps which template it came from, and the budgets the template gives it are
      set once it is made, or kept (`MishkaAutomation.Resources.Changes.TemplateBudgets`).
    * The Templates page tries the draft once in the sandbox before the person creates it, and a
      sandbox run needs its workflow: the page makes the draft with `try: true` (`template_try`),
      its try is a sandbox run of it (so "Try it once in the sandbox" is already done), and
      "Create the workflow" keeps it (`:keep_template`). A try the person leaves for another
      template is dropped with its runs (`:drop_template_try`); only the person who made it may.
    * The One step type page runs one step type once in the sandbox the same way:
      `:create_step_type_try` (a site's) and `:master_create_step_type_try` (a master's, on the
      site `site_id`) make a try whose draft is that one step with the settings its window holds
      (`MishkaAutomation.Resources.Changes.FromStepType`), dropped by `:drop_template_try` when
      the window runs it again (`MishkaAutomation.StepType.Page.TryRun`).
    * A try ends with the page that made it (the tab closed, the page left:
      `MishkaAutomation.Template.Page.Try.watch/2`), and the Workflows list never shows one. For a try
      a stopped node left behind, the AshOban trigger `:sweep_template_tries` removes every one older
      than a day, with its runs, each hour (`:sweep_template_try`).
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [AshOban],
    authorizers: [Ash.Policy.Authorizer]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes
  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.{TenantContext, TenantIsolation}

  attributes do
    attribute :template_key, :string do
      public? true
      constraints max_length: 200
      description "The key of the template it was made from (`MishkaAutomation.Template`)."
    end

    attribute :template_try, :boolean do
      allow_nil? false
      public? true
      default false
      description "A draft the Templates page made to try a template; false once it is kept."
    end
  end

  oban do
    triggers do
      trigger :sweep_template_tries do
        action :sweep_template_try
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(template_try == true and state == :draft and inserted_at < ago(1, :day))
        queue(:automation)
        scheduler_cron("41 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Engine.Workers.SweepTemplateTries)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.SweepTemplateTries)
      end
    end
  end

  actions do
    destroy :sweep_template_try do
      description "Removes a try of a template nobody kept, a day after it was made, with its runs."
      require_atomic? false
      validate attribute_equals(:template_try, true)
      validate attribute_equals(:state, :draft)
    end

    create :create_from_template do
      description "Makes a draft on the person's own site from a template and the answers to its questions, at level 1, or 2 when its own approval asks before anything changes."
      accept [:project_id]

      argument :template, :string do
        allow_nil? false
        constraints max_length: 200
      end

      argument :name, :string do
        description "The workflow's name; the template's when left out, refused when blank."
        constraints allow_empty?: true
      end

      argument :answers, :map, default: %{}

      argument :instead, :map do
        default %{}

        description "What its steps use in place of what the site lacks, such as another job of the AI steps (`MishkaAutomation.Template.Need`)."
      end

      argument :draft, :map do
        public? false
        description "The template's draft with the answers, put by `FromTemplate`."
      end

      argument :try, :boolean do
        default false
        description "A draft made to try the template, kept later by `:keep_template`."
      end

      validate {TenantContext, require_master: false}
      change Changes.FromTemplate
      change Changes.TemplateBudgets

      validate {TenantIsolation,
                field: :project_id,
                resource: MishkaAutomation.Project,
                message: dgettext_noop("errors", "Project not found or not of your site.")}

      validate MishkaAutomation.Resources.Validations.ScriptWriter
      validate MishkaAutomation.Resources.Validations.MachinePicker
      change Changes.StartDraft
      validate MishkaAutomation.Resources.Validations.MemoryOn
      change relate_actor(:created_by, allow_nil?: true)
      change relate_actor(:owner, allow_nil?: true)
      change Changes.PutOwner
    end

    create :master_create_from_template do
      description "Makes a draft from a template on the site `site_id` a master picks, at level 1, or 2 when its own approval asks before anything changes."
      accept [:project_id, :site_id]

      argument :template, :string do
        allow_nil? false
        constraints max_length: 200
      end

      argument :name, :string do
        description "The workflow's name; the template's when left out, refused when blank."
        constraints allow_empty?: true
      end

      argument :answers, :map, default: %{}

      argument :instead, :map do
        default %{}

        description "What its steps use in place of what the site lacks, such as another job of the AI steps (`MishkaAutomation.Template.Need`)."
      end

      argument :draft, :map do
        public? false
        description "The template's draft with the answers, put by `FromTemplate`."
      end

      argument :try, :boolean do
        default false
        description "A draft made to try the template, kept later by `:keep_template`."
      end

      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Changes.FromTemplate
      change Changes.TemplateBudgets

      validate {TenantIsolation,
                field: :project_id,
                resource: MishkaAutomation.Project,
                message: dgettext_noop("errors", "Project not found or not of your site.")}

      validate MishkaAutomation.Resources.Validations.ScriptWriter
      validate MishkaAutomation.Resources.Validations.MachinePicker
      change Changes.StartDraft
      validate MishkaAutomation.Resources.Validations.MemoryOn
      change relate_actor(:created_by, allow_nil?: true)
      change relate_actor(:owner, allow_nil?: true)
      change Changes.PutOwner
    end

    create :create_step_type_try do
      description "Makes a try of one step type on the person's own site: a draft of that one step, run once in the sandbox."
      accept []

      argument :step_type, :string do
        allow_nil? false
        constraints max_length: 120
      end

      argument :step_name, :string do
        allow_nil? false
        constraints max_length: 60
      end

      argument :output, :string do
        allow_nil? false
        constraints max_length: 40, match: ~r/^[a-z][a-z0-9_]*$/
      end

      argument :settings, :map, default: %{}

      argument :draft, :map do
        public? false
        description "The one step's draft, put by `FromStepType`."
      end

      validate {TenantContext, require_master: false}
      change Changes.FromStepType

      validate {TenantIsolation,
                field: :project_id,
                resource: MishkaAutomation.Project,
                message: dgettext_noop("errors", "Project not found or not of your site.")}

      validate MishkaAutomation.Resources.Validations.ScriptWriter
      validate MishkaAutomation.Resources.Validations.MachinePicker
      change Changes.StartDraft
      validate MishkaAutomation.Resources.Validations.MemoryOn
      change relate_actor(:created_by, allow_nil?: true)
      change relate_actor(:owner, allow_nil?: true)
      change Changes.PutOwner
    end

    create :master_create_step_type_try do
      description "Makes a try of one step type on the site `site_id` a master picks: a draft of that one step, run once in the sandbox."
      accept [:site_id]

      argument :step_type, :string do
        allow_nil? false
        constraints max_length: 120
      end

      argument :step_name, :string do
        allow_nil? false
        constraints max_length: 60
      end

      argument :output, :string do
        allow_nil? false
        constraints max_length: 40, match: ~r/^[a-z][a-z0-9_]*$/
      end

      argument :settings, :map, default: %{}

      argument :draft, :map do
        public? false
        description "The one step's draft, put by `FromStepType`."
      end

      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Changes.FromStepType

      validate {TenantIsolation,
                field: :project_id,
                resource: MishkaAutomation.Project,
                message: dgettext_noop("errors", "Project not found or not of your site.")}

      validate MishkaAutomation.Resources.Validations.ScriptWriter
      validate MishkaAutomation.Resources.Validations.MachinePicker
      change Changes.StartDraft
      validate MishkaAutomation.Resources.Validations.MemoryOn
      change relate_actor(:created_by, allow_nil?: true)
      change relate_actor(:owner, allow_nil?: true)
      change Changes.PutOwner
    end

    update :keep_template do
      description "Keeps a draft made to try a template: \"Create the workflow\"."
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate attribute_equals(:template_try, true)
      change set_attribute(:template_try, false)
      change Changes.TemplateBudgets
    end

    update :master_keep_template do
      description "Keeps a draft made to try a template: \"Create the workflow\", on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate attribute_equals(:template_try, true)
      change set_attribute(:template_try, false)
      change Changes.TemplateBudgets
    end

    destroy :drop_template_try do
      description "Drops a draft made to try a template that was not kept, with its runs."
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate attribute_equals(:template_try, true)
      validate attribute_equals(:state, :draft)
    end

    destroy :master_drop_template_try do
      description "Drops a draft made to try a template that was not kept, with its runs, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate attribute_equals(:template_try, true)
      validate attribute_equals(:state, :draft)
    end
  end

  policies do
    policy action([
             :create_from_template,
             :master_create_from_template,
             :create_step_type_try,
             :master_create_step_type_try,
             :keep_template,
             :master_keep_template
           ]) do
      authorize_if Master

      authorize_if {AccessPermissions,
                    permissions: ["admin:dashboard:automation:*", "admin:api:automation:*"]}

      authorize_if {ProjectRole, role: :editor}
    end

    policy action([:drop_template_try, :master_drop_template_try]) do
      authorize_if expr(created_by_id == ^actor(:id))
    end
  end
end
