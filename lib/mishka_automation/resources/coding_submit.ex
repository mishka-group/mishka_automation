# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CodingSubmit do
  @moduledoc """
  What the agent of a coding task handed in, once: one `round` of its checks (#24, #70). A round starts
  as an address its agent may send the commits to, once and for ten minutes; then the site's server
  runner takes it, and what that says of each check is kept here
  (`MishkaAutomation.Coding.Checks`).

  | `state` | When |
  |---|---|
  | `:open` | the address waits for the commits |
  | `:queued` | they are here and wait for the server runner |
  | `:checking` | the server runner has them |
  | `:passed`, `:failed` | every check passed, or one failed |
  | `:no_result` | something could not be said, with `why`; it never counts as passed |
  | `:closed` | the task was stopped or freed before it was over |

  `patch` is what was handed in, read only by who asks for it by name: no list and no message
  carries it. "Run the checks again" makes a round of its own that points at the first (`source`), so
  an earlier answer is never changed. Only a hash of the address is kept.

  `automation:agents` reads the rounds of a site. Everything else is done by
  `MishkaAutomation.Coding.Checks` alone, for an agent, for the server runner, or for the person whom
  `MishkaAutomation.CodingTask`'s `:check_again` lets do it. A round goes with its task. Each change
  is announced on `MishkaAutomation.Topics.coding/1` as `"submit"`, with its ids and its state.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshOban]

  alias MishkaAutomation.CodingMachine
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @over [:passed, :failed, :no_result, :closed]
  @system [
    :open,
    :renew,
    :arrive,
    :rerun,
    :send_out,
    :hear,
    :finish,
    :tell,
    :silent,
    :engine_read
  ]
  @queued_minutes 120
  @checking_minutes 75

  postgres do
    table "mishka_automation_coding_submits"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :task, on_delete: :delete
      reference :machine, on_delete: :nilify
      reference :checker, on_delete: :nilify
      reference :source, on_delete: :nilify
    end

    custom_indexes do
      index [:token_hash], unique: true, where: "token_hash IS NOT NULL", all_tenants?: true
      index [:state, :id], where: "state IN ('queued', 'checking')"
      index [:task_id, :round], all_tenants?: true
      index [:machine_id], where: "machine_id IS NOT NULL", all_tenants?: true
      index [:checker_id], where: "checker_id IS NOT NULL", all_tenants?: true
      index [:source_id], where: "source_id IS NOT NULL", all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :silent do
        action :silent
        read_action :engine_read
        use_tenant_from_record?(true)

        where expr(
                (state == :queued and handed_in_at < ago(^@queued_minutes, :minute)) or
                  (state == :checking and sent_at < ago(^@checking_minutes, :minute))
              )

        queue(:automation)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.CodingSubmit.Workers.Silent)
        scheduler_module_name(MishkaAutomation.CodingSubmit.Schedulers.Silent)
      end
    end
  end

  actions do
    read :read do
      description "What agents handed in on one site."
      primary? true
      pagination offset?: true, keyset?: true, required?: false, countable: true
    end

    read :engine_read do
      description "The trigger's read: every site's rounds when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :open do
      description "A round whose address waits for the commits of an agent."
      primary? true

      accept [
        :task_id,
        :machine_id,
        :attempt,
        :round,
        :fix_round,
        :summary,
        :token_hash,
        :token_ends_at,
        :base,
        :wanted
      ]
    end

    update :renew do
      description "A new address for a round nothing came to yet; the old one ends."
      accept [:summary, :token_hash, :token_ends_at]
      change filter(expr(state == :open))
    end

    update :arrive do
      description "The commits came: the address is used up, and the round waits for the server runner."

      accept [:patch, :bytes, :sha256, :subjects, :files, :added, :removed]
      change filter(expr(state == :open and token_ends_at > now()))
      change set_attribute(:state, :queued)
      change set_attribute(:token_hash, nil)
      change set_attribute(:handed_in_at, &DateTime.utc_now/0)
    end

    create :rerun do
      description "A person asked for the checks again: a round of its own over the same commits."

      accept [
        :task_id,
        :machine_id,
        :source_id,
        :attempt,
        :round,
        :fix_round,
        :summary,
        :base,
        :wanted,
        :bytes,
        :sha256,
        :subjects,
        :files,
        :added,
        :removed
      ]

      change set_attribute(:state, :queued)
      change set_attribute(:handed_in_at, &DateTime.utc_now/0)
    end

    update :send_out do
      description "The server runner takes the round; it is sent again when the runner never heard of it."
      accept [:checker_id, :box]
      change filter(expr(state in [:queued, :checking]))
      change set_attribute(:state, :checking)
      change set_attribute(:sent_at, &DateTime.utc_now/0)
      change atomic_update(:sent, expr(sent + 1))
    end

    update :hear do
      description "What the server runner knows so far."
      accept [:tree, :commits, :results, :refused]
      change filter(expr(state == :checking))
    end

    update :finish do
      description "The round is over."
      accept [:state, :why, :tree, :commits, :results, :refused, :evidence]
      change filter(expr(state not in ^@over))
      change set_attribute(:token_hash, nil)
      change set_attribute(:ended_at, &DateTime.utc_now/0)
    end

    update :tell do
      description "Its agent heard how the round ended."
      accept []
      change set_attribute(:told_at, &DateTime.utc_now/0)
    end

    update :silent do
      description "No server runner took the round, or the one that did says nothing any more: it has no result."
      require_atomic? false
      accept []
      manual MishkaAutomation.Coding.Checks.Silent
    end
  end

  policies do
    bypass [action([:silent, :engine_read]), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(@system) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: CodingMachine.readers()}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"
    transform &__MODULE__.said/1

    publish_all :create, [[nil, :site_id], "agents"], event: "submit"
    publish_all :update, [[nil, :site_id], "agents"], event: "submit", except: [:tell]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :open
      constraints one_of: [:open, :queued, :checking | @over]
    end

    attribute :round, :integer do
      allow_nil? false
      public? true
      constraints min: 1
      description "Which one of the task it is, over all its claims."
    end

    attribute :attempt, :integer do
      allow_nil? false
      public? true
      description "The claim of the task it was handed in under."
    end

    attribute :fix_round, :integer do
      allow_nil? false
      public? true
      default 0
      description "The fix round of the task it was handed in after."
    end

    attribute :summary, :string, public?: true, constraints: [max_length: 1000]
    attribute :token_hash, :string, sensitive?: true
    attribute :token_ends_at, :utc_datetime_usec

    attribute :base, :string do
      allow_nil? false
      public? true
      constraints match: ~r/\A([0-9a-f]{40}|[0-9a-f]{64})\z/
      description "The commit it starts from."
    end

    attribute :patch, :binary do
      select_by_default? false
      sensitive? true
      description "What was handed in, as `git format-patch` wrote it."
    end

    attribute :bytes, :integer, allow_nil?: false, public?: true, default: 0
    attribute :sha256, :string, public?: true

    attribute :subjects, {:array, :string} do
      allow_nil? false
      public? true
      default []
      description "The first line of each commit."
    end

    attribute :files, {:array, :map} do
      allow_nil? false
      public? true
      default []
      description "Each changed file: its path, and the lines that were added and removed."
    end

    attribute :added, :integer, allow_nil?: false, public?: true, default: 0
    attribute :removed, :integer, allow_nil?: false, public?: true, default: 0

    attribute :wanted, {:array, :string} do
      allow_nil? false
      public? true
      default []
      description "The checks of the round, by key, in their order."
    end

    attribute :box, :string, public?: true, constraints: [max_length: 80]

    attribute :results, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description "What each check said: its key, where it ran, its state, seconds and last lines."
    end

    attribute :tree, :string do
      public? true
      constraints max_length: 64

      description "The hash of the tree the checks ran on. Only a commit with this tree is what was checked."
    end

    attribute :commits, :integer, public?: true
    attribute :why, :string, public?: true, constraints: [max_length: 1000]

    attribute :evidence, :map do
      public? true
      description "The tests before and after, and whether the failing one came first."
    end

    attribute :refused, {:array, :map}, allow_nil?: false, public?: true, default: []
    attribute :sent, :integer, allow_nil?: false, default: 0
    attribute :handed_in_at, :utc_datetime_usec, public?: true
    attribute :sent_at, :utc_datetime_usec, public?: true
    attribute :ended_at, :utc_datetime_usec, public?: true
    attribute :told_at, :utc_datetime_usec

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

    belongs_to :task, MishkaAutomation.CodingTask, allow_nil?: false, public?: true

    belongs_to :machine, CodingMachine do
      public? true
      description "The machine whose agent handed it in."
    end

    belongs_to :checker, CodingMachine do
      public? true
      description "The machine the checks ran on, the site's server runner."
    end

    belongs_to :source, __MODULE__ do
      public? true
      description "The round whose commits are checked again."
    end
  end

  identities do
    identity :one_round, [:task_id, :round]
  end

  @doc "What a page hears of a change: which round it is and its state, never what was handed in."
  @spec said(Ash.Notifier.Notification.t()) :: %{data: map()}
  def said(%{data: submit}),
    do: %{data: Map.take(submit, [:id, :site_id, :task_id, :round, :state])}

  @doc "The states of a round that is over."
  @spec over() :: [atom()]
  def over, do: @over
end
