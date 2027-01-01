# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.KnowledgeShareRequest do
  @moduledoc """
  A note that asks to reach wider (#235): where it is now (`from`, `MishkaAutomation.Knowledge.Share.place/1`),
  where it asks to go (`to_scope` in `to_memory_id`), who asked and why, who decides, the answer,
  its reason and when to look at it again. Nothing reaches wider until a person says so
  (`MishkaAutomation.Knowledge.Share`).

  ## Its life

  `state` is a state machine (`AshStateMachine`): `open → approved | kept_narrow | taken_back`.
  Undo (`:undo`) puts an approved or kept-narrow request back to `open`, and the look-again date
  (`look_again_at`) brings an approved one back by the `:look_again` trigger, so shared memory
  ages under a person's eye.

  A request is asked on the Note page (`:ask`, "Ask to share it wider", `origin: :asked`) or opens
  by itself in the note's own transaction (`:open_for`): a new note that asks for the whole site
  is kept narrow (`:kept`), a note a memory or a plugin holds waits held (`:held`), a reviewer's
  lesson waits held and asks for its project (`:lesson`), a capture for
  the whole site waits in its capturer's notebook (`:kept`), and a move to a wider memory waits
  where it is (`:moved`). At most one request of a note is open (`:one_open`).

  ## Deciding

  Each open request has a decision card in Decisions (`card_id`, `MishkaAutomation.Wait` of
  purpose `:share`, the card class `share`), the one approval pattern of Automation: a person
  approves or keeps it narrow by answering that card, on Decisions or on Knowledge ("Approve",
  "Keep narrow"), and the answer decides the request (`MishkaAutomation.Resources.Changes.ShareAnswered`).
  Approving puts the note at the place picked, never wider than asked, in the same transaction
  as the answer, with its pieces (`MishkaAutomation.KnowledgeNote :reach`), so search follows at
  once. Who may answer is the card's audience (`MishkaAutomation.Decisions.Audience`): the person
  picked to decide, else whoever holds `admin:dashboard:automation:knowledge:share` on the site, a
  site admin on their own site and a master on any.

  Take it back (`:take_back`) is the asker's or a decider's; Undo (`:undo`) is the decider's, for
  ten minutes after the answer. What an Undo or the look-again date clears, and who took a request
  back, stays in `past` (`MishkaAutomation.Resources.Changes.KnowledgeShareLog`), so the note's
  Sharing tab tells every answer.

  ## Who reads the note

  Asking to share a note lets the people who decide read it on its card, until they have decided
  (`MishkaAutomation.Decisions.Audience.hub_lock/1`). So a note that is one person's own asks only
  by that person's own hand: they asked on its page, kept it for the whole site or moved it to a wider
  memory (`owner_asked`). An agent's or a workflow's wish for one opens no request: the note stays
  theirs and they are told how to ask (`MishkaAutomation.Knowledge.KeptNotice`). A request of such a
  note with no such ask is one nobody else may answer, and the owner's own ask takes its place.

  ## Reading

  A decider reads every request of the site; anyone else the ones they asked. `note_title` is the
  title for who reads the note or its card, and nil for anyone else; `decidable` says whether the
  reader may decide it now. Changes are
  broadcast on `automation:knowledge_share:<site_id>:changed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshStateMachine, AshOban],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.KnowledgeShareAdmin]

  alias MishkaAutomation.Knowledge.Share
  alias MishkaAutomation.Resources.Calculations.KnowledgeShareRead

  alias MishkaAutomation.Resources.Changes.{
    KnowledgeShareLog,
    KnowledgeShareOpen,
    KnowledgeShareUndo
  }

  alias MishkaAutomation.Resources.Checks.{KnowledgeReach, Master}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @readers [
    "admin:dashboard:automation:knowledge",
    "admin:api:automation:knowledge",
    "admin:dashboard:automation:knowledge:write",
    "admin:api:automation:knowledge:write",
    "admin:dashboard:automation:knowledge:memory",
    "admin:api:automation:knowledge:memory",
    "admin:dashboard:automation:knowledge:share",
    "admin:api:automation:knowledge:share"
  ]
  @writers [
    "admin:dashboard:automation:knowledge:write",
    "admin:api:automation:knowledge:write"
  ]
  @engine [:engine_read, :open_for, :decide, :look_again, :close]
  @asked [:note_id, :to_scope, :why, :decider_id]

  postgres do
    table "mishka_automation_knowledge_share_requests"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :note, on_delete: :delete
      reference :to_memory, on_delete: :delete
      reference :asked_by, on_delete: :nilify
      reference :decider, on_delete: :nilify
      reference :decided_by, on_delete: :nilify
      reference :card, on_delete: :nilify
      reference :decided_memory, on_delete: :nilify
    end

    identity_wheres_to_sql one_open: "state = 'open'"

    custom_indexes do
      index [:site_id, :state, :inserted_at]
      index [:note_id], all_tenants?: true
      index [:to_memory_id], all_tenants?: true
      index [:decided_memory_id], where: "decided_memory_id IS NOT NULL", all_tenants?: true
      index [:asked_by_id], where: "asked_by_id IS NOT NULL", all_tenants?: true
      index [:decider_id], where: "decider_id IS NOT NULL", all_tenants?: true
      index [:decided_by_id], where: "decided_by_id IS NOT NULL", all_tenants?: true
      index [:card_id], where: "card_id IS NOT NULL", all_tenants?: true

      index [:look_again_at],
        where: "state = 'approved' AND look_again_at IS NOT NULL",
        all_tenants?: true
    end
  end

  state_machine do
    state_attribute :state
    initial_states [:open]
    default_initial_state :open

    transitions do
      transition :decide, from: :open, to: [:approved, :kept_narrow]
      transition :take_back, from: :open, to: :taken_back
      transition :master_take_back, from: :open, to: :taken_back
      transition :close, from: :open, to: :taken_back
      transition :undo, from: [:approved, :kept_narrow], to: :open
      transition :master_undo, from: [:approved, :kept_narrow], to: :open
      transition :look_again, from: :approved, to: :open
    end
  end

  oban do
    triggers do
      trigger :look_again do
        action :look_again
        read_action :engine_read
        use_tenant_from_record?(true)

        # Not while a newer request about its note is open, nor once a newer approval decided its place.
        where expr(
                state == :approved and not is_nil(look_again_at) and look_again_at <= now() and
                  not exists(
                    requests_of_note,
                    id != parent(id) and
                      (state == :open or
                         (state == :approved and decided_at > parent(decided_at)))
                  )
              )

        queue(:automation)
        worker_priority(5)
        scheduler_cron("41 4 * * *")
        max_attempts(3)

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Knowledge.Workers.LookAgain)
        scheduler_module_name(MishkaAutomation.Knowledge.Schedulers.LookAgain)
      end
    end
  end

  actions do
    defaults [:read]

    read :master_read do
      description "The share requests of every site, for a master."
      multitenancy :bypass_all
      validate {TenantContext, require_master: true}
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :engine_read do
      description "The trigger's read: every site's requests when no tenant is given (its scheduler), one site's when it is (its worker)."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    read :of_note do
      description "Every request of one note of the person's own site, newest first: its Sharing tab's history."
      argument :note_id, :uuid, allow_nil?: false
      filter expr(note_id == ^arg(:note_id))
      prepare build(sort: [inserted_at: :desc, id: :desc], limit: 20)
    end

    create :ask do
      description "Asks to share a note of the person's own site wider: only a place wider than where it is, with why; a person who may share decides."
      accept @asked
      validate present([:why, :to_scope])
      validate {TenantContext, require_master: false}
      change set_attribute(:origin, :asked)
      change KnowledgeShareOpen
    end

    create :master_ask do
      description "Asks to share a note of the site a master names wider."
      accept [:site_id | @asked]
      validate present([:site_id, :why, :to_scope])
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change set_attribute(:origin, :asked)
      change KnowledgeShareOpen
    end

    create :open_for do
      description "Opens the request a note asks by itself, in the note's own transaction: kept narrow, held, a capture for the whole site, or a move to a wider memory."

      accept [
        :note_id,
        :origin,
        :from,
        :to_scope,
        :to_memory_id,
        :why,
        :asked_by_id,
        :asked_through,
        :owner_asked
      ]

      change KnowledgeShareOpen
    end

    update :decide do
      description "Keeps a card's answer on its request: approved (with the place picked) or kept narrow; `MishkaAutomation.Resources.Changes.ShareAnswered` moves the note."
      require_atomic? false

      accept [
        :decided_scope,
        :decided_memory_id,
        :answer_reason,
        :look_again_at,
        :decided_by_id
      ]

      argument :answer, :atom, allow_nil?: false, constraints: [one_of: [:approved, :kept_narrow]]
      change transition_state(arg(:answer))
      change set_attribute(:decided_at, &DateTime.utc_now/0)
    end

    update :take_back do
      description "Takes back an open request of the person's own site: its card closes and the note stays where it is."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change {KnowledgeShareLog, step: :take_back}
      change {KnowledgeShareUndo, step: :take_back}
    end

    update :master_take_back do
      description "Takes back an open request of any site: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {KnowledgeShareLog, step: :take_back}
      change {KnowledgeShareUndo, step: :take_back}
    end

    update :close do
      description "Closes the open request of a note that left (archived, or deleted with its memory or project): its card closes too."
      require_atomic? false
      accept []
      change {KnowledgeShareUndo, step: :close}
    end

    update :undo do
      description "Takes back the answer of a request of the person's own site, for the person who gave it and for ten minutes: the note goes back where it was and the request is open again with a new card."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change {KnowledgeShareLog, step: :undo}
      change {KnowledgeShareUndo, step: :undo}
    end

    update :master_undo do
      description "Takes back the answer of a request of any site: a master who gave it."
      require_atomic? false
      multitenancy :bypass
      accept []
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {KnowledgeShareLog, step: :undo}
      change {KnowledgeShareUndo, step: :undo}
    end

    update :look_again do
      description "Brings an approved request back once its look-again date came: open with a new card, the note still shared, so a person keeps it or keeps it narrow again. The trigger's own."
      require_atomic? false
      accept []
      # Its owner's ask was for the time it was asked: a note that is their own again asks anew.
      change set_attribute(:owner_asked, false)
      change {KnowledgeShareLog, step: :again}
      change {KnowledgeShareUndo, step: :again}
    end
  end

  policies do
    bypass [action(@engine), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(@engine) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action([:ask, :master_ask]) do
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy action([:undo, :master_undo]) do
      authorize_if {AccessPermissions, permissions: Share.sharers()}
    end

    policy always() do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: Share.sharers()}
      authorize_if expr(asked_by_id == ^actor(:id))
    end

    # In a run, no request of a note that is still one person's own: it names the note.
    policy action_type([:read, :update]) do
      authorize_if {KnowledgeReach, of: :request}
    end

    policy action([:take_back, :master_take_back]) do
      authorize_if {AccessPermissions, permissions: Share.sharers()}
      authorize_if expr(asked_by_id == ^actor(:id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:knowledge_share"

    publish_all :create, [[nil, :site_id], "changed"]
    publish_all :update, [[nil, :site_id], "changed"]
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
      constraints one_of: [:open, :approved, :kept_narrow, :taken_back]
    end

    attribute :origin, :atom do
      allow_nil? false
      public? true
      default :asked
      constraints one_of: [:asked, :kept, :held, :moved, :lesson]

      description "How it opened: a person asked on the Note page, a new note was kept narrow, a memory or a plugin held it, a move to a wider memory waits, or a lesson a reviewer kept."
    end

    attribute :from, :map do
      allow_nil? false
      public? true
      default %{}
      description "Where the note was when it asked (`MishkaAutomation.Knowledge.Share.place/1`)."
    end

    attribute :to_scope, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:personal, :step, :run, :workflow, :repository, :project, :site]
    end

    attribute :why, :string do
      public? true
      constraints max_length: 500
      description "Why more runs should read it, or why it was held."
    end

    attribute :asked_through, :atom do
      allow_nil? false
      public? true
      default :person
      constraints one_of: [:person, :agent, :workflow]
    end

    attribute :owner_asked, :boolean do
      allow_nil? false
      public? false
      default false

      description "The owner of a note that is one person's own asked by their own hand, so whoever decides may read it on the card."
    end

    attribute :decided_scope, :atom do
      public? true
      constraints one_of: [:personal, :step, :run, :workflow, :repository, :project, :site]

      description "The place the answer picked: any the request offers, its owner's alone for a held note of a notebook."
    end

    attribute :answer_reason, :string do
      public? true
      constraints max_length: 300

      description "A note for the log of an approval, or why it was kept narrow (shown to the one who asked)."
    end

    attribute :look_again_at, :utc_datetime_usec, public?: true
    attribute :decided_at, :utc_datetime_usec, public?: true

    attribute :again, :integer do
      allow_nil? false
      public? true
      default 0
      description "How often its look-again date brought it back."
    end

    attribute :past, {:array, :map} do
      allow_nil? false
      public? false
      default []

      description "What became of it before, oldest first: `what` (approved, kept_narrow, undone, again, taken_back), `scope` of an approval, `why`, `by_id` and `at`."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      attribute_public? false
      public? true
    end

    belongs_to :note, MishkaAutomation.KnowledgeNote,
      allow_nil?: false,
      public?: true,
      attribute_writable?: true

    has_many :requests_of_note, __MODULE__ do
      source_attribute :note_id
      destination_attribute :note_id
      public? false
      description "Every request about its note, this one too."
    end

    belongs_to :to_memory, MishkaAutomation.KnowledgeMemory,
      allow_nil?: false,
      public?: true,
      attribute_writable?: true

    belongs_to :decided_memory, MishkaAutomation.KnowledgeMemory do
      public? true
      attribute_writable? true
    end

    belongs_to :asked_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      attribute_writable? true
    end

    belongs_to :decider, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      attribute_writable? true
      description "The person picked to decide; none: anyone who may share notes on the site."
    end

    belongs_to :decided_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      attribute_writable? true
    end

    belongs_to :card, MishkaAutomation.Wait, public?: true, attribute_writable?: true
  end

  calculations do
    calculate :note_title, :string, {KnowledgeShareRead, says: :title} do
      public? true
      description "The title of its note, for who may read it; nil for anyone else."
    end

    calculate :decidable, :boolean, {KnowledgeShareRead, says: :decidable} do
      public? true
      description "Whether the reader may approve it or keep it narrow now."
    end

    calculate :asked_since,
              :boolean,
              expr(
                exists(
                  requests_of_note,
                  id != parent(id) and
                    (state == :open or
                       (state != :taken_back and inserted_at > parent(inserted_at)))
                )
              ) do
      public? false

      description "Its note was asked about again after it, so its answer is history and can't be undone."
    end

    calculate :asked_by_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonText, relationship: :asked_by} do
      public? true
    end

    calculate :decider_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonText, relationship: :decider} do
      public? true
    end

    calculate :decided_by_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonText, relationship: :decided_by} do
      public? true
    end
  end

  # What a request shows of its note is read whoever looks, but its title (`note_title`).
  aggregates do
    first :title_of_note, :note, :title do
      public? false
      multitenancy :bypass
      authorize? false
    end

    first :note_owner_id, :note, :owner_id do
      public? true
      multitenancy :bypass
      authorize? false
    end

    first :note_scope, :note, :scope do
      public? true
      multitenancy :bypass
      authorize? false
    end

    first :note_project_name, [:note, :project], :name do
      public? true
      multitenancy :bypass
      authorize? false
    end

    first :to_memory_name, :to_memory, :name do
      public? true
      multitenancy :bypass
      authorize? false
    end
  end

  identities do
    identity :one_open, [:note_id] do
      where expr(state == :open)
      message "It already asks to be shared."
    end
  end
end
