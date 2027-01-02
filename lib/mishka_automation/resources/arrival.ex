# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Arrival do
  @moduledoc """
  One thing somebody outside the site sent to a door of a workflow, such as an issue on GitHub, as the
  day's limits count it (`MishkaAutomation.Arrivals`). It names the `door`, the `place` behind it, the
  `writer` as a hash and the `thing` by its number or key. It keeps no word they wrote.

  | State | The thing |
  |---|---|
  | `:checked` | was within the limits, so it counts in the day |
  | `:held` | came over a limit (`held_for`: the writer's, or the place's) and waits for a person |
  | `:let_go` | was held, and a person said to check it all the same |
  | `:left` | was held, and a person said to leave it alone |

  `opens_card` marks the one held row whose run asks the person for all of them.

  Only the engine writes and reads it, so nobody has a policy for it. `day` is the site's own day and
  decides the count, no more: a row goes with the site's signals, after their days, one that waits 30 days later
  (`MishkaAutomation.Resources.Actions.TrimSignals`), and with its workflow.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "mishka_automation_arrivals"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :run, on_delete: :nilify
    end

    identity_index_names one_step: "mishka_automation_arrivals_one_step_index"

    custom_indexes do
      index [:workflow_id, :day], all_tenants?: true

      index [:workflow_id],
        name: "mishka_automation_arrivals_held_index",
        where: "state = 'held'",
        all_tenants?: true

      index [:run_id], all_tenants?: true
      index [:site_id, :inserted_at]
    end
  end

  actions do
    defaults [:read]

    create :count do
      description "The engine counts one thing that came, within the limits or held over one."

      accept [
        :workflow_id,
        :run_id,
        :step_id,
        :door,
        :place,
        :writer,
        :thing,
        :day,
        :state,
        :held_for,
        :opens_card
      ]
    end

    update :take do
      description "A person answered for the things that wait: they are checked all the same, or left alone."
      accept [:state, :taken_by_run_id]
      change filter(expr(state == :held))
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

    attribute :step_id, :string do
      allow_nil? false
      public? true
      constraints max_length: 120
      description "The step that counted it: a step run again counts it once."
    end

    attribute :door, :string do
      allow_nil? false
      public? true
      constraints max_length: 40
      description "Where it came in, such as `github`."
    end

    attribute :place, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
      description "The place behind the door, such as a repository."
    end

    attribute :writer, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
      description "Who wrote it, as a hash: the name stands on the card alone."
    end

    attribute :thing, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
      description "Its number or key at the door."
    end

    attribute :day, :date do
      allow_nil? false
      public? true
      description "The site's day it came on."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:checked, :held, :let_go, :left]
      description "Whether it was checked, waits for a person, or what the person said."
    end

    attribute :held_for, :atom do
      public? true
      constraints one_of: [:writer, :place]
      description "Whose limit it came over."
    end

    attribute :opens_card, :boolean do
      allow_nil? false
      public? true
      default false
      description "Whether its run asks the person for all that wait with it."
    end

    attribute :taken_by_run_id, :uuid do
      public? true
      description "The run whose person answered for it."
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

    belongs_to :workflow, MishkaAutomation.Workflow, allow_nil?: false, public?: true
    belongs_to :run, MishkaAutomation.Run, public?: true
  end

  identities do
    identity :one_step, [:run_id, :step_id]
  end
end
