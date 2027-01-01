# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ModelJob do
  @moduledoc """
  Which model of a site does one job (`docs/ai.md`, ADR 0042): an AI step names a job
  (`default`, `fast_cheap`, `writing`, `hardest`, `judge`, or one a plugin adds on
  `"automation:model_jobs"`, `MishkaAutomation.AI.Job`), never a model, so a change of model here
  is one change for every step with that job. One row per job and site (`:job_in_site`).

    * `model` is the model that does it, and `effort` how hard it thinks (`low`, `medium`, `high`,
      `max`);
    * `fallback` is the model it falls back to when its model or provider is off or refuses; nil
      is "stop", the step ends as "unknown".

  `:set` writes a job's row whether it has one or not (an upsert on `:job_in_site`), checked by
  `MishkaAutomation.Resources.Validations.ModelJobRules`: the job is installed, both models are
  of the site, on and passed their conformance test, a job never falls back to its own model, and
  a job that differs from another (the judge from the writer, `apart/1`) never shares a model
  with it, as its model or its fallback. `:clear` deletes a job's row, so the job has no model until
  one is picked again. A person
  holding the Automation settings area sets their site's jobs; a master any site's
  (`:master_set` with its `site_id`, `:master_clear`). A person who may build workflows reads them.
  `MishkaAutomation.AI.Models.for_job/2` reads one in one read.

  Every write is announced on `automation:model_job:[<site_id>:]created|updated|destroyed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub, MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook]

  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Resources.Changes.JudgeChanged
  alias MishkaAutomation.Resources.Validations.ModelJobRules
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:settings", "admin:api:automation:settings"]
  @readers ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"] ++ @writers
  @set [:job, :model_id, :effort, :fallback_id]

  postgres do
    table "mishka_automation_model_jobs"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :model, on_delete: :delete
      reference :fallback, on_delete: :nilify
    end

    custom_indexes do
      index [:model_id], all_tenants?: true
      index [:fallback_id], where: "fallback_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The jobs of the site, each with its model, its effort and its fallback."
      primary? true
      pagination keyset?: true, required?: false
    end

    read :master_read do
      description "The jobs of every site: a master on All sites."
      multitenancy :bypass
      pagination keyset?: true, required?: false
      validate {TenantContext, require_master: true}
    end

    create :set do
      description "Sets which model of the site does a job, with its effort and its fallback (none: stop); the job's row is kept or made."
      primary? true
      accept @set
      upsert? true
      upsert_identity :job_in_site
      upsert_fields [:model_id, :effort, :fallback_id, :updated_at]
      validate {TenantContext, require_master: false}
      validate ModelJobRules
      change JudgeChanged
    end

    create :master_set do
      description "Sets which model of the site `site_id` does a job: a master."
      accept [:site_id | @set]
      upsert? true
      upsert_identity :job_in_site
      upsert_fields [:model_id, :effort, :fallback_id, :updated_at]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate ModelJobRules
      change JudgeChanged
    end

    destroy :clear do
      description "Takes a job of the site from its model: its steps stop until it has one again."
      primary? true
      require_atomic? false
      validate {TenantContext, require_master: false}
    end

    destroy :master_clear do
      description "Takes a job of any site from its model: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type([:create, :destroy]) do
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy always() do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:model_job"

    publish_all :create, [[nil, :site_id], "created"]
    publish_all :destroy, [[nil, :site_id], "destroyed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :job, :string do
      allow_nil? false
      public? true
      constraints max_length: 80
      description "The key of its job kind (`MishkaAutomation.Plugins`, kind `:model_jobs`)."
    end

    attribute :effort, :atom do
      allow_nil? false
      public? true
      default :medium
      constraints one_of: [:low, :medium, :high, :max]
      description "How hard its model thinks."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      public? true
    end

    belongs_to :model, MishkaAutomation.Model do
      allow_nil? false
      public? true
      description "The model that does the job."
    end

    belongs_to :fallback, MishkaAutomation.Model do
      public? true
      description "The model it falls back to; nil: the step stops as \"unknown\"."
    end
  end

  calculations do
    calculate :model_name, :string, expr(model.name) do
      description "What a page calls the model that does it."
    end
  end

  identities do
    identity :job_in_site, [:job]
  end

  @doc """
  The jobs whose model answers for `job`, in order: itself, the one that stands in for it when the site set it no
  model (`stands_in` of its kind, and so on), and `default`.
  """
  @spec chain(String.t()) :: [String.t()]
  def chain(job), do: Enum.uniq(stood_in(job, [], 2) ++ ["default"])

  defp stood_in(job, before, left) do
    with true <- left > 0,
         {:ok, module} <- Plugins.fetch(:model_jobs, job),
         %{stands_in: next} when is_binary(next) <- module.info() do
      stood_in(next, [job | before], left - 1)
    else
      _nobody -> Enum.reverse([job | before])
    end
  end

  @doc """
  The jobs `job` must never share a model with (`MishkaAutomation.Plugins`, `:model_jobs`): its
  kind's `differs_from`, and every job whose kind differs from it. The judge's is `["writing"]`,
  the writer's `["judge"]`. Neither job uses a model the other uses, as its model or as its
  fallback.
  """
  @spec apart(String.t()) :: [String.t()]
  def apart(job) do
    :model_jobs
    |> Plugins.all()
    |> Enum.filter(&(Plugins.values(&1).differs_from == job))
    |> Enum.map(&Plugins.key/1)
    |> Kernel.++(differs_from(job))
    |> Enum.filter(&is_binary/1)
    |> Enum.uniq()
  end

  defp differs_from(job) do
    case Plugins.fetch(:model_jobs, job) do
      {:ok, module} -> [Plugins.values(module).differs_from]
      :error -> []
    end
  end
end
