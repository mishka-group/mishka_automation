# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.LevelChange do
  @moduledoc """
  One entry of the ledger of levels (#37) and of a workflow's level history (#56, the Trust tab):
  the level it was made at (`created`), a raise a person approved (`raised`), a drop by a person
  or by itself (`dropped`, with no `by` when nobody did it), a request to go up that was
  refused (`refused`: `from` is the level it stays at, `level` the one it asked for), or the
  answer to a request taken back by its answerer (`undone`: for a raise `from` is the level it
  went up to and `level` the one it is back at, for a refusal both are the level it stays at;
  `evidence["undoes"]` is the entry it takes back), or a request to go up that ended by itself:
  `closed` when its workflow moved (its level changed, or it was paused or archived), `expired`
  when nobody answered it in time (`from` the level it was asked from, `level` the one it asked
  for, `evidence["request_id"]` the request; `MishkaAutomation.Resources.Changes.LevelRequestEnded`), or its own rule set, changed or taken away
  (`rule`: `from` and `level` are the level it has, `evidence["rule"]` the numbers before and after, the
  site's of that moment and which were easier; `MishkaAutomation.Resources.Changes.SetTrustRule`).
  The site's own rule changed is a `rule` of no workflow, with no level: `reason` says what changed and
  `evidence["site_rule"]` keeps the values before and after (`:site_rule`, written by
  `MishkaAutomation.Settings.StandIns.save_plugin_settings/4` in the save's transaction; nobody calls it).
  Only `created`, `raised` and `dropped` change a level (`MishkaAutomation.Workflow`'s
  `level_since`). Each keeps
  why, who, the evidence on record at that moment and, for a raise, the day it ends (`until`) and,
  when it was raised anyway, the reason given (`anyway`).

  Each row keeps the workflow's name at that moment (`workflow_name`), so a workflow's history
  stays readable after the workflow is deleted: its rows stay, with no `workflow_id`. Deleting a
  site still deletes its rows.

  A row is written only as the listener of `:level_changed` (`MishkaAutomation.Engine.Signals`),
  inline in the action that changed the level or answered the request, so a level that changes
  always leaves its row and a row is never written alone: `:record` passes only as that listener,
  and no person may call it. So the row holds no rule for agents: one here would refuse, through
  the MCP hub, every action that writes a row (making a workflow, lowering its level); the raise
  is kept for a person on `MishkaAutomation.Workflow`'s `:raise_level` instead. The ledger is append only: there is no update or destroy action.

  `:ledger` reads one site's raises, drops, refusals, changes of a rule and requests that closed or expired (not the
  level a workflow was made at),
  `:master_ledger` every site's (a master on All sites), the newest first, kept by `kind` and found
  by the words of `q` (the workflow's name as the row keeps it, the reason, who). It reads as its workflow does
  (`MishkaAutomation.Resources.Fragments.WorkflowRecordPolicies`), and its workflow is read with
  `:read_any`, so a master on All sites reads each entry's workflow too.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    fragments: [
      MishkaAutomation.Resources.Fragments.WorkflowRecordPolicies,
      MishkaAutomation.Resources.Fragments.LevelChangeTable,
      MishkaAutomation.Resources.Fragments.SiteFilter
    ]

  postgres do
    table "mishka_automation_level_changes"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :workflow, on_delete: :nilify
      reference :by, on_delete: :nilify
    end

    custom_indexes do
      index [:workflow_id], all_tenants?: true
      index [:workflow_id, :inserted_at]
      index [:site_id, :inserted_at]
      index [:by_id], all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    read :of_workflow do
      description "One workflow's level history, the newest first."
      argument :workflow_id, :uuid, allow_nil?: false
      filter expr(workflow_id == ^arg(:workflow_id))
      prepare build(sort: [inserted_at: :desc, id: :desc])
    end

    read :ledger do
      description "One site's ledger, the newest first, kept by kind, by who (nobody, with alone) and since a time, and found by words."

      argument :kind, :atom,
        constraints: [one_of: [:raised, :dropped, :refused, :closed, :expired, :rule]]

      argument :q, :string, constraints: [max_length: 120]
      argument :alone, :boolean, default: false
      argument :since, :utc_datetime_usec
      filter expr(kind != :created)
      prepare MishkaAutomation.Resources.Preparations.LedgerSearch
      pagination keyset?: true, offset?: true, required?: false, default_limit: 8
    end

    read :master_ledger do
      description "Every site's ledger, the newest first, kept by kind, by who (nobody, with alone) and since a time, and found by words: a master on All sites."
      multitenancy :bypass

      argument :kind, :atom,
        constraints: [one_of: [:raised, :dropped, :refused, :closed, :expired, :rule]]

      argument :q, :string, constraints: [max_length: 120]
      argument :alone, :boolean, default: false
      argument :since, :utc_datetime_usec
      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
      filter expr(kind != :created)
      prepare MishkaAutomation.Resources.Preparations.LedgerSearch
      pagination keyset?: true, offset?: true, required?: false, default_limit: 8
    end

    create :record do
      description "Keeps one entry of the ledger; only `:level_changed` writes it."

      accept [
        :workflow_id,
        :workflow_name,
        :level,
        :from,
        :reason,
        :by_id,
        :kind,
        :evidence,
        :until,
        :anyway
      ]

      require_attributes [:level]
      change {MishkaAutomation.Resources.Changes.TellLog, line: :level}
    end

    create :site_rule do
      description "Keeps that the site's own rule was changed, and what in it, as one entry of the ledger (`MishkaAutomation.Settings.StandIns`)."
      accept [:reason, :evidence]
      change set_attribute(:kind, :rule)
      change relate_actor(:by, allow_nil?: true)
    end
  end

  policies do
    bypass [action(:record), signal_in(MishkaAutomation.Engine.Signals, :level_changed)] do
      authorize_if always()
    end

    policy action([:record, :site_rule]) do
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

    attribute :workflow_name, :string do
      public? true
      constraints max_length: 120
      description "The workflow's name at that moment; kept when the workflow is deleted."
    end

    attribute :level, :integer do
      public? true
      constraints min: 1, max: 4
      description "The level it has from then on; nil when the site's own rule changed."
    end

    attribute :from, :integer do
      public? true
      constraints min: 1, max: 4
      description "The level before; nil when the workflow was made."
    end

    attribute :reason, :string do
      public? true
      constraints max_length: 500
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true
      default :created

      constraints one_of: [
                    :created,
                    :raised,
                    :dropped,
                    :refused,
                    :undone,
                    :closed,
                    :expired,
                    :rule
                  ]
    end

    attribute :evidence, :map do
      public? true

      description "The evidence on record at that moment (`MishkaAutomation.Workflow.Trust.snapshot/2`)."
    end

    attribute :until, :utc_datetime_usec do
      public? true
      description "When a raise ends; nil for every other entry."
    end

    attribute :anyway, :string do
      public? true
      constraints max_length: 500

      description "Why a master or the site's owner raised it with a line of its gate missing (`MishkaAutomation.Workflow.Trust.raise_check/3`; the lines in `evidence[\"missing\"]`); nil for a raise with its evidence full."
    end

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :workflow, MishkaAutomation.Workflow do
      public? true
      read_action :read_any

      description "The workflow it is about; nil once that workflow is deleted (`workflow_name` stays)."
    end

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "Who changed it; nil when nobody did."
    end
  end

  signals_in do
    from MishkaAutomation.Engine.Signals do
      on :level_changed, :record
    end
  end

  calculations do
    calculate :by_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonText, relationship: :by} do
      public? true
      description "Who changed it as the reader may see them, a master's included."
    end
  end
end
