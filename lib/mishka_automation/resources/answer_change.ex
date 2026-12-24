# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AnswerChange do
  @moduledoc """
  The answer of an outside service that is not like the good ones a workflow's step remembered (#345,
  ADR 0070): one row a workflow, step and remembered shape, written only by the engine
  (`MishkaAutomation.Engine.ChangedAnswers`), as `MishkaAutomation.RefusedStreak` is for a refused
  connection.

  `:began` opens a spell: the run whose card asks a person (`run`), what differed (`mark`, no value), and
  the step as that run kept it, for the tries of a step that only reads (`reads`). While it is `open`,
  the workflow's later starts wait, and so do its runs at that step
  (`MishkaAutomation.WaitReason.Answer`). It ends with a yes on the card (`:let_through`, which keeps what
  was let through and when, for the runs that waited), with an answer that is as before (`:back`), or
  with the workflow's next publish, which deletes its rows. A no (`:said_no`) asks nobody again: what waits
  goes on by the other two.

  The `:try_again` trigger asks the service again every #{MishkaAutomation.Connection.Skips.try_every_minutes()}
  minutes while a spell of a read is open; a step that changes something is never tried by itself.

  It goes with its run, so nothing waits for a card that is gone.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban]

  alias MishkaAutomation.Connection.Skips
  alias MishkaAutomation.Engine.ChangedAnswers

  @try_every Skips.try_every_minutes()

  postgres do
    table "mishka_automation_answer_changes"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :run, on_delete: :delete
    end

    custom_indexes do
      index [:workflow_id], all_tenants?: true
      index [:run_id], all_tenants?: true

      index [:tried_at],
        name: "mishka_automation_answer_changes_open_index",
        where: "open AND reads",
        all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :try_again do
        action :try_again
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(open and reads and tried_at <= ago(^@try_every, :minute))
        queue(:automation)
        scheduler_cron("* * * * *")
        lock_for_update?(false)
        max_attempts(1)
        worker_module_name(MishkaAutomation.Engine.Workers.TryChangedAnswer)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.TryChangedAnswer)
      end
    end
  end

  actions do
    defaults [:read, :destroy]

    read :engine_read do
      description "The spells of every site, for the engine's tries."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :began do
      description "A spell opens with the run whose card asks a person; one that is open already stays as it is."
      accept [:workflow_id, :run_id, :name, :step_name, :step, :mark, :reads]
      upsert? true
      upsert_identity :one

      upsert_fields [
        :run_id,
        :step_name,
        :step,
        :mark,
        :reads,
        :open,
        :said_no,
        :since,
        :tried_at
      ]

      upsert_condition expr(not open)
      return_skipped_upsert? true
    end

    update :let_through do
      description "A person let the change through on the card of its run: the runs that waited for it go on."
      change filter(expr(open))
      change set_attribute(:open, false)
      change atomic_update(:let_mark, expr(mark))
      change set_attribute(:let_at, &DateTime.utc_now/0)
    end

    update :said_no do
      description "A person did not let the change through: the spell stays, and asks nobody again."
      change filter(expr(open))
      change set_attribute(:said_no, true)
    end

    update :back do
      description "The answer is like the good ones again, or the run that asked is gone."
      change filter(expr(open))
      change set_attribute(:open, false)
    end

    update :try_again do
      description "The engine asks the service again, for a step that only reads."
      require_atomic? false
      change set_attribute(:tried_at, &DateTime.utc_now/0)

      change after_transaction(fn _changeset, result, _context ->
               with {:ok, row} <- result, do: ChangedAnswers.try_again(row)
               result
             end)
    end
  end

  policies do
    bypass AshOban.Checks.AshObanInteraction do
      authorize_if always()
    end

    policy always() do
      forbid_if always()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints max_length: 200

      description "What waits for it names it so (`MishkaAutomation.Engine.ChangedAnswers.name/2`)."
    end

    attribute :step_name, :string do
      public? true
      constraints max_length: 200
      description "The step's name, for the pages."
    end

    attribute :step, :map do
      allow_nil? false
      description "The step as the run kept it: its type, its settings and its checks."
    end

    attribute :mark, :string do
      allow_nil? false
      constraints max_length: 64
      description "Which change it is: a mark of the fields and what is different about each."
    end

    attribute :reads, :boolean do
      allow_nil? false
      public? true
      default false
      description "Whether the step only reads, so the engine may ask again by itself."
    end

    attribute :open, :boolean do
      allow_nil? false
      public? true
      default true
      description "Whether the workflow waits for it now."
    end

    attribute :said_no, :boolean do
      allow_nil? false
      public? true
      default false
      description "Whether a person answered its card with no."
    end

    attribute :since, :utc_datetime_usec do
      allow_nil? false
      public? true
      default &DateTime.utc_now/0
      description "When the spell began."
    end

    attribute :tried_at, :utc_datetime_usec do
      allow_nil? false
      public? true
      default &DateTime.utc_now/0
      description "When the service was last asked."
    end

    attribute :let_mark, :string do
      constraints max_length: 64
      description "The change a person let through last."
    end

    attribute :let_at, :utc_datetime_usec do
      public? true
      description "When: only a run made before it goes on with that change."
    end

    timestamps()
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site, allow_nil?: false
    belongs_to :workflow, MishkaAutomation.Workflow, allow_nil?: false, public?: true
    belongs_to :run, MishkaAutomation.Run, allow_nil?: false, public?: true
  end

  identities do
    identity :one, [:name]
  end
end
