# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CodingMessage do
  @moduledoc """
  What a person and an agent say to one another on a coding task (`MishkaAutomation.CodingTask`,
  #40, #70), kept until the other side reads it (`read_at`).

    * `from: :person`: words for the agent. It has no open line to the site, so it reads them with
      the answer of its next call (`MishkaAutomation.Coding.Tasks.unread/1`), once.
    * `from: :workflow`: why a later step of its workflow sent the work back, read the same way.
    * `from: :agent`: a request, what it wants to do in `text` and the reason in `why`. A card in
      Decisions asks for it (`MishkaAutomation.Coding.Tasks.Ask`); `answer`, `note` and `person`
      are what came back. The same request that still waits is one row and one card.

  `automation:agents` reads them, `automation:agents:write` writes to an agent. Each write is
  announced on `MishkaAutomation.Topics.coding/1` as `"message"`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [GuardedStruct.AshResource]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.CodingMachine
  alias MishkaAutomation.Resources.Calculations.PersonText
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @system [:hint, :sent_back, :ask, :answer, :close, :told]

  postgres do
    table "mishka_automation_coding_messages"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    identity_wheres_to_sql one_request: "\"from\" = 'agent' AND read_at IS NULL"

    references do
      reference :site, on_delete: :delete
      reference :task, on_delete: :delete
      reference :person, on_delete: :nilify
    end

    custom_indexes do
      index [:task_id, :id], all_tenants?: true
      index [:person_id], where: "person_id IS NOT NULL", all_tenants?: true
    end
  end

  guardedstruct do
    auto_wire true

    field :text, :string,
      derives: "sanitize(no_control, trim) validate(string, not_empty, max_len=2000)"

    field :why, :string,
      derives: "sanitize(no_control, trim) validate(optional=[string, max_len=1000])"
  end

  actions do
    read :read do
      description "What was said on the coding tasks of one site."
      primary? true
      pagination offset?: true, keyset?: true, required?: false, countable: true
    end

    read :master_list do
      description "What was said on the coding tasks of every site: a master on All sites."
      multitenancy :bypass_all
      validate {TenantContext, require_master: true}
    end

    create :say do
      description "A person writes to the agent that has a task; it reads it at its next call."
      primary? true
      accept [:task_id, :text]
      validate {TenantContext, require_master: false}
      validate MishkaAutomation.Coding.Tasks.Held
      change set_attribute(:from, :person)
      change relate_actor(:person, allow_nil?: true)
    end

    create :hint do
      description "What the next agent of a task that starts again should know (`CodingTask :again`)."
      accept [:task_id, :person_id, :text]
      change set_attribute(:from, :person)
    end

    create :sent_back do
      description "Why the workflow asks for the next round of its task (`CodingTask :next_round`)."
      accept [:task_id, :text]
      change set_attribute(:from, :workflow)
    end

    create :ask do
      description "An agent asks to do something or for a person's words; the same request that still waits stays one."
      accept [:task_id, :text, :why, :wants, :digest]
      upsert? true
      upsert_identity :one_request
      upsert_fields [:updated_at]
      change set_attribute(:from, :agent)
    end

    update :answer do
      description "What a person answered in Decisions."
      accept [:answer, :note, :person_id]
      change filter(expr(is_nil(answer)))
    end

    update :told do
      description "The other side read it."
      accept []
      change filter(expr(is_nil(read_at)))
      change set_attribute(:read_at, &DateTime.utc_now/0)
    end

    update :close do
      description "A request nobody needs an answer to any more: its task was stopped or freed."
      accept []
      change filter(expr(is_nil(read_at)))
      change set_attribute(:answer, :closed)
      change set_attribute(:read_at, &DateTime.utc_now/0)
    end
  end

  policies do
    policy action(@system) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: CodingMachine.readers()}
    end

    policy action(:say) do
      authorize_if {AccessPermissions, permissions: CodingMachine.writers()}
    end

    policy action_type([:read, :create]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"
    publish_all :create, [[nil, :site_id], "agents"], event: "message"
    publish_all :update, [[nil, :site_id], "agents"], event: "message"
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :from, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:person, :workflow, :agent]]

    attribute :text, :string, allow_nil?: false, public?: true, constraints: [max_length: 2000]
    attribute :why, :string, public?: true, constraints: [max_length: 1000]
    attribute :digest, :string, description: "A request's own words, hashed: the same is one."

    attribute :answer, :atom,
      public?: true,
      constraints: [one_of: [:approved, :rejected, :answered, :closed]]

    attribute :wants, :atom do
      allow_nil? false
      public? true
      default :yes
      constraints one_of: [:yes, :words]
      description "What an agent asks for: a yes, or a person's words, kept in `note`."
    end

    attribute :note, :string, public?: true, constraints: [max_length: 2000]
    attribute :read_at, :utc_datetime_usec, public?: true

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

    belongs_to :person, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end
  end

  calculations do
    calculate :person_text, :string, {PersonText, relationship: :person}, public?: true
  end

  identities do
    identity :one_request, [:task_id, :digest] do
      where expr(from == :agent and is_nil(read_at))
    end
  end

  @doc "Sends `text` to the agent that has `task`, as `actor`."
  @spec say(MishkaAutomation.CodingTask.t(), String.t(), map()) :: {:ok, t()} | {:error, term()}
  def say(task, text, actor) do
    __MODULE__
    |> Ash.Changeset.for_create(:say, %{task_id: task.id, text: text},
      actor: actor,
      tenant: task.site_id
    )
    |> Ash.create()
  end
end
