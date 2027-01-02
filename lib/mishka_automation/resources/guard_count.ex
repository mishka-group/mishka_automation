# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.GuardCount do
  @moduledoc """
  What came through one door from one writer on one day of the site (#392), the sum of all servers
  (`MishkaAutomation.Guard.Counts`). `name` is the hash of who wrote it, never their name or address
  (`MishkaAutomation.Guard.Limits.writer/2`), or what the door has as a whole: `all` messages, those `held` for a person or the next
  day, and its `money`, in millionths of a US dollar.

  Only the engine writes and reads it, so nobody has a policy for it. A row goes with the site's signals, after their days
  (`MishkaAutomation.Resources.Actions.TrimSignals`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "mishka_automation_guard_counts"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
    end

    custom_indexes do
      index [:site_id, :day]
    end
  end

  actions do
    defaults [:read]

    create :add do
      description "The engine adds what one server counted to a day's count."
      accept [:door, :name, :day, :count]
      upsert? true
      upsert_identity :one_day
      upsert_fields [:count, :updated_at]
      change atomic_update(:count, expr(count + upsert_conflict(:count)))
    end

    destroy :trimmed do
      description "One row the nightly trim of the site's signals deletes."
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

    attribute :door, :string do
      allow_nil? false
      public? true
      constraints max_length: 80
      description "The door: a trigger's id, or what else lets words in."
    end

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints max_length: 80
      description "The hash of who wrote it, or `all`, `held` or `money` for the door as a whole."
    end

    attribute :day, :date do
      allow_nil? false
      public? true
      description "The site's day."
    end

    attribute :count, :integer do
      allow_nil? false
      public? true
      default 0
      description "How many, or the millionths of a US dollar."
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
  end

  identities do
    identity :one_day, [:door, :name, :day]
  end
end
