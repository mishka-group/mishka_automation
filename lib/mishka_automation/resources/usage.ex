# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Usage do
  @moduledoc """
  One call that spent (#257): a model call, an embed or a rerank of Knowledge (`:knowledge`,
  #294), a tool call or a coding agent's turn, with what it
  cost. A core row, not an AI one: tools and coding agents spend too (#27 splits the spend into
  models, Knowledge, tools and coding agents by `kind`).

  It names where the call came from (the run, its step run and the turn inside the step, the
  workflow and its project), who started the run (`started_by_id`, `started_by_kind`, as
  `MishkaAutomation.Run` keeps them), the bot and the team when one did it, and whose budget it
  counts against (`person_id`: the person who started the run, the person whose own agent ran
  the step, or the owner of the bot that started it; `own_agent` marks the second). The model's
  provider and model are plain keys (the provider's key, the model's id), not links to their
  rows, so a row outlives a removed provider. A tool call names its tool and, through the hub, its
  MCP server.

  `tokens_in` is the input the call was charged for uncached; `cache_read` and `cache_write` are
  counted apart, as the providers bill them, `seconds` is the length of a recording that was
  written out (billed by the minute), and `reasoning` too when the price list prices it
  (else the provider counts it in `tokens_out`). `cost` is in US dollars, a decimal, and
  `cost_from` says where it came from: the provider's own number (`:provider`), the model's
  price list in `llm_db`, refreshed once a day (`:price_list`), that list for only some of the kinds of token the call
  used (`:partial`: a cache read or write it has no price for is not counted), or neither
  (`:none`, cost 0). `day` is the site's day
  when it was spent, in the site's time zone (`MishkaAutomation.Spend.today/2`).

  ## Writing

  Only `MishkaAutomation.Spend.record/1` writes one (`:record`, in AshOban's private context, as
  the engine's other writes); no person writes, changes or deletes a usage row: it is append
  only, with no update or destroy action. A row is written once by its `key`
  (`run:step:visit:attempt:turn:call`, `MishkaAutomation.Spend.key/6`): the write is an upsert
  on the key that changes nothing on a second write, and only a first write emits `:spent`
  (`MishkaAutomation.Spend.Signals`), which adds it to its day's line
  (`MishkaAutomation.UsageDay`) in the same transaction. So a crashed try run again, a retried job or a
  replayed turn adds nothing, while a step's next try (its retry policy) bills and keeps its own
  calls. Its queries: the insert of the row and the upsert of its day line,
  in one transaction, and no read.

  ## Reading

  A person who holds the workflow or the run area of Automation reads the usage of their own
  site (`:read`); a master reads one site at a time, by its tenant, or every site at once
  (`:every_site`, for All sites). A page sums the day lines, never these rows, except for what a
  day line cannot say (`MishkaAutomation.Spend.Page`): the calls of the last two minutes (on the
  `(site_id, inserted_at)` index), one run's calls (on `run_id`) and the steps a person's own
  agent did (on the partial `own_agent` index).

  ## Real time

  Each first write is broadcast on `automation:<site_id>:spend` and, for a master on All sites,
  `automation:spend` (`MishkaAutomation.Topics.spend/1`), the usage row as the notification's
  data; a repeated write broadcasts nothing.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @kinds [:model, :knowledge, :tool, :agent, :eval]
  @cost_from [:provider, :price_list, :partial, :none]
  @started_by [:person, :bot, :schedule, :event, :webhook, :chat, :signal, :source, :workflow]
  @readers [
    "admin:dashboard:automation:workflow",
    "admin:api:automation:workflow",
    "admin:dashboard:automation:run",
    "admin:api:automation:run"
  ]

  @doc "The kinds of call that spend: a model's, Knowledge's (an embed or a rerank), a tool's, a coding agent's, and a model's for a trial of an eval suite."
  @spec kinds() :: [atom()]
  def kinds, do: @kinds

  @doc "Where a call's cost comes from (`cost_from`)."
  @spec cost_from() :: [atom()]
  def cost_from, do: @cost_from

  @doc "The permission names whose holders read a site's usage and its day lines."
  @spec readers() :: [String.t()]
  def readers, do: @readers

  postgres do
    table "mishka_automation_usages"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
    end

    custom_indexes do
      index [:run_id], where: "run_id IS NOT NULL"
      index [:site_id, :inserted_at]
      index [:site_id, :person_id, :day], where: "own_agent"

      # what writing lessons spent this month (`MishkaAutomation.Learning.Writer.line/1`)
      index [:site_id, :inserted_at],
        name: "mishka_automation_usages_lesson_writer_index",
        where: "job = 'lesson_writer'"
    end
  end

  actions do
    read :read do
      description "What each model, tool and agent call of the person's own site cost."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :every_site do
      description "Every site's calls at once, for what a master on All sites counts (the Control room)."
      multitenancy :bypass
      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
    end

    create :record do
      description "Spend's own: keeps one call that spent, once by its key."

      accept [
        :key,
        :run_id,
        :step_run_id,
        :turn,
        :workflow_id,
        :project_id,
        :groups,
        :started_by_id,
        :started_by_kind,
        :trigger_id,
        :person_id,
        :bot_id,
        :team_id,
        :own_agent,
        :kind,
        :provider,
        :provider_id,
        :model,
        :job,
        :tool,
        :mcp_server,
        :day,
        :tokens_in,
        :tokens_out,
        :cache_read,
        :cache_write,
        :reasoning,
        :seconds,
        :cost,
        :cost_from,
        :fell_back,
        :refused
      ]

      upsert? true
      upsert_identity :one_key
      upsert_fields [:key]

      emit MishkaAutomation.Spend.Signals, :spent, dynamic?: true
      change MishkaAutomation.Resources.Changes.EmitSpent
    end
  end

  policies do
    bypass [action(:record), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(:record) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"
    publish :record, [[nil, :site_id], "spend"], filter: &MishkaAutomation.Spend.first_write?/1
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
      public? true
      constraints max_length: 300

      description "What makes the call one: `run:step:visit:attempt:turn:call` for a step's call (`MishkaAutomation.Spend.key/6`)."
    end

    attribute :run_id, :uuid, public?: true
    attribute :step_run_id, :uuid, public?: true

    attribute :turn, :integer do
      public? true
      constraints min: 0
      description "The turn inside the step (an agent's loop); nil for a step of one call."
    end

    attribute :workflow_id, :uuid, public?: true
    attribute :project_id, :uuid, public?: true

    attribute :groups, {:array, :string} do
      allow_nil? false
      default []
      public? true

      description "The keys of the workflow's groups with a budget of their own it counts against, in its run (`MishkaAutomation.Spend.GroupCap`)."
    end

    attribute :started_by_id, :uuid, public?: true

    attribute :started_by_kind, :atom do
      public? true
      constraints one_of: @started_by
      description "How the run was started, as `MishkaAutomation.Run` keeps it."
    end

    attribute :trigger_id, :uuid do
      public? true

      description "The trigger that started the run, whose money for the day it counts in (`MishkaAutomation.Guard.Limits`)."
    end

    attribute :person_id, :uuid do
      public? true

      description "Whose budget it counts against: who started the run, whose own agent ran the step, or who owns the bot."
    end

    attribute :bot_id, :uuid, public?: true
    attribute :team_id, :uuid, public?: true

    attribute :own_agent, :boolean do
      allow_nil? false
      default false
      public? true
      description "Whether a person's own agent ran the step."
    end

    attribute :kind, :atom, allow_nil?: false, public?: true, constraints: [one_of: @kinds]

    attribute :provider_id, :uuid do
      public? true

      description "The provider's row the call went through, for its own monthly cap; a plain id, so the row outlives a removed provider."
    end

    attribute :provider, :string do
      public? true
      constraints max_length: 120
      description "The provider's key, a plain key and not a link to its row."
    end

    attribute :model, :string do
      public? true
      constraints max_length: 200
      description "The model's id, as the provider names it."
    end

    attribute :job, :string do
      public? true
      constraints max_length: 120
      description "The job the model was picked for (default, fast and cheap, judge…)."
    end

    attribute :tool, :string, public?: true, constraints: [max_length: 200]

    attribute :mcp_server, :string do
      public? true
      constraints max_length: 200
      description "The MCP server the tool was called through, when it was."
    end

    attribute :day, :date do
      allow_nil? false
      public? true
      description "The site's day it was spent on, in the site's time zone."
    end

    attribute :tokens_in, :integer,
      allow_nil?: false,
      default: 0,
      public?: true,
      constraints: [min: 0]

    attribute :tokens_out, :integer,
      allow_nil?: false,
      default: 0,
      public?: true,
      constraints: [min: 0]

    attribute :cache_read, :integer,
      allow_nil?: false,
      default: 0,
      public?: true,
      constraints: [min: 0]

    attribute :cache_write, :integer,
      allow_nil?: false,
      default: 0,
      public?: true,
      constraints: [min: 0]

    attribute :reasoning, :integer,
      allow_nil?: false,
      default: 0,
      public?: true,
      constraints: [min: 0]

    attribute :seconds, :integer do
      public? true
      constraints min: 0

      description "How long the recording was that the call wrote out, in seconds; nil for any other call."
    end

    attribute :cost, :decimal do
      allow_nil? false
      default Decimal.new(0)
      public? true
      constraints min: 0
      description "What it cost, in US dollars."
    end

    attribute :cost_from, :atom do
      allow_nil? false
      default :none
      public? true
      constraints one_of: @cost_from
      description "Where the cost came from: the provider's number, the price list, or neither."
    end

    attribute :fell_back, :boolean do
      allow_nil? false
      default false
      public? true
      description "Whether the call used the job's fallback model."
    end

    attribute :refused, :boolean do
      allow_nil? false
      default false
      public? true
      description "Whether the provider refused the call."
    end

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      attribute_public? false
      public? true
    end
  end

  calculations do
    calculate :tokens,
              :integer,
              expr(tokens_in + tokens_out + cache_read + cache_write + reasoning) do
      public? true

      description "Every token the call was charged for: in, out, cache read and written, reasoning."
    end
  end

  identities do
    identity :one_key, [:key]
  end
end
