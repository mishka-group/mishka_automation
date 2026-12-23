# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubClaim do
  @moduledoc """
  One keyed call of the MCP hub that changes something (#273, ADR 0044): the row the door
  (`MishkaAutomation.Hub.Call`, through `MishkaAutomation.Hub.Claims`) writes before the tool runs,
  so a second call with the same `key` on the same site never runs it again.

    * `key`: the caller's own name for the call, unique in its site. An agent step's is
      `run:step:visit:turn:call`; an outside agent's is the one it sent, under its own sign-in
      and person (`MishkaAutomation.Hub.Claims.of_client/2`).
    * `tool`, `user_id` and `input_hash` (SHA-256 of the tool and its arguments): what the key
      stands for. The same key for another person, tool or input is refused.
    * `state`: `:asked` while a person decides first (`call_id` the call that waits), `:started`
      before the tool runs, `:done` once its end is known. A claim found `:started` by a second
      call may have run: its end is not known.
    * `outcome` (`:ok` or `:failed`) and `result`, the door's answer, sealed
      (`MishkaCmsCore.Settings.seal/2`), so a copy of the database holds none of it.
    * `run_id`: the run whose step made the call, nil for another caller.

  `:start` is one insert that a second one of the same key skips, whichever of two callers comes
  first; the skipped one reads the row that is there.

  Kept `keep_days/0` days (the `:forget` trigger, nightly). Only the door writes and reads one
  (`authorize?: false`): every person, a master too, is refused.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban]

  @keep_days 7

  postgres do
    table "mishka_automation_hub_claims"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
    end

    custom_indexes do
      index [:inserted_at], all_tenants?: true
      index [:call_id], where: "call_id IS NOT NULL"
    end
  end

  oban do
    triggers do
      trigger :forget do
        action :forget
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(inserted_at < ago(^@keep_days, :day))
        queue(:automation)
        scheduler_cron("43 3 * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.HubClaim.Workers.Forget)
        scheduler_module_name(MishkaAutomation.HubClaim.Schedulers.Forget)
      end
    end
  end

  actions do
    defaults [:read]

    read :engine_read do
      description "The `:forget` trigger's read: every site's claims when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :start do
      description "Claims a key before its call runs; a key claimed before answers the row that holds it, unchanged."
      accept [:key, :tool, :user_id, :run_id, :input_hash, :state]

      upsert? true
      upsert_identity :one_key
      upsert_condition expr(false)
      return_skipped_upsert? true
    end

    update :wait do
      description "Names the asked call whose card decides whether the claimed call runs."
      accept [:call_id]
    end

    update :run do
      description "A person approved the asked call: from here its tool may have run."
      change set_attribute(:state, :started)
    end

    update :finish do
      description "Writes how the claimed call ended and its sealed answer."
      accept [:outcome, :result]
      change set_attribute(:state, :done)
    end

    destroy :forget do
      description "Forgets a claim: one older than `keep_days/0` days, or one whose call was refused before its tool ran."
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

    attribute :key, :string do
      allow_nil? false
      constraints max_length: 500
      description "The caller's name for the call, unique in its site."
    end

    attribute :tool, :string, allow_nil?: false, constraints: [max_length: 160]

    attribute :user_id, :uuid do
      allow_nil? false
      description "Whom the call acts as."
    end

    attribute :run_id, :uuid do
      description "The run whose workflow step made the call; nil for another caller."
    end

    attribute :input_hash, :binary do
      allow_nil? false
      description "SHA-256 of the tool's name and its arguments."
    end

    attribute :state, :atom do
      allow_nil? false
      default :started
      constraints one_of: [:asked, :started, :done]
    end

    attribute :call_id, :uuid do
      description "The asked call (`MishkaAutomation.HubCall`) this one waits for; nil when it asked nobody."
    end

    attribute :outcome, :atom, constraints: [one_of: [:ok, :failed]]

    attribute :result, :string do
      sensitive? true
      description "The door's answer, sealed."
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
    end
  end

  identities do
    identity :one_key, [:key]
  end

  @doc "How many days a claim is kept: the `:forget` trigger forgets an older one each night."
  @spec keep_days() :: pos_integer()
  def keep_days, do: @keep_days
end
