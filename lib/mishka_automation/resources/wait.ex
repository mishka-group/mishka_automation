# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Wait do
  @moduledoc """
  What a `MishkaAutomation.Run` waits for, between two pieces (ADR 0004): a timer (`until`) or a
  person's decision (`decision`: the prompt, who answers, the form, when it expires). Its answer,
  or its time, starts the next piece. `open` until then; `answered`, `expired` or `cancelled`
  after. The Decisions page reads the open decisions. Only the engine makes them; reading follows
  the run's project role.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.RunRecordPolicies]

  postgres do
    table "mishka_automation_waits"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :run, on_delete: :delete
      reference :answered_by, on_delete: :nilify
    end

    custom_indexes do
      index [:site_id, :state]
    end
  end

  actions do
    defaults [:read]
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:wait"

    publish_all :create, [:site_id, "changed"]
    publish_all :update, [:site_id, "changed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :step_id, :string, allow_nil?: false, public?: true
    attribute :visit, :integer, allow_nil?: false, default: 1, public?: true

    attribute :kind, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:timer, :decision]
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :open
      constraints one_of: [:open, :answered, :expired, :cancelled]
    end

    attribute :until, :utc_datetime_usec, public?: true
    attribute :decision, :map, public?: true
    attribute :answer, :map, public?: true
    attribute :answered_at, :utc_datetime_usec, public?: true
    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :run, MishkaAutomation.Run, allow_nil?: false, public?: true

    belongs_to :answered_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end
  end
end
