# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WaitCard do
  @moduledoc """
  A decision wait as the card of the Decisions page (#30, ADR 0007): no second table, the wait the
  engine locks, wakes on and expires is the card. What the deck filters, sorts and counts on is a
  column of its own; the rest is the `decision` map (`MishkaAutomation.Decisions.Card`).

    * `card_class`: the kind of card, a key of a `MishkaAutomation.CardClass` (`pub`, `out`,
      `risk`, `ask`, `approval`, `level`, or an extension's);
    * `risk_class`: the key of the `MishkaAutomation.RiskClass` of a step it covers, when one
      does, which the Trust page counts its asks by;
    * `title`: the card's title;
    * `asked`: who may answer, as the step named them (`user:<id>`, `role:<role>`,
      `permission:<name>`);
    * `urgent`: whether the step that asks is set to Urgent (`MishkaAutomation.StepType.Human`);
    * `answer_kind` (`approved`, `changes`, `rejected`, `answered`), `reason_kind` (`wrong`,
      `not_now`, `should_not`, `other`), `answered_where` (`admin`, or `chat` with its
      platform in `answered_in`), `waited_seconds` and
      `then_text`: how it was answered;
    * `given_to`, `given_by`, `given_at`, `given_note`: who the card was given to (`:give`), until
      it is taken back (`:take_back`);
    * `remind_at` and `reminders_sent`: the next reminder and how many went.

  ## One record's cards

  `:document_cards` reads the waiting MCP hub cards of calls on one record (`document_id`, the
  decision's `about`), only those the actor may answer, by the deck's own rule: the builder's
  Assistant tab answers them in place (`MishkaAutomation.Hooks.BuilderAgentCards`). Anyone signed
  in may run it; what they read is only what they may answer.

  ## Reminders and the menu count

  Every minute the `:remind` trigger reminds the people of the cards whose `remind_at` has come
  (`MishkaAutomation.Resources.Changes.Remind`), and after any change the site's open cards are
  counted for the menu, after the commit (`MishkaAutomation.Resources.Notifiers.CountCards`); when
  a node starts, `:count_cards` (`@reboot`) counts every site's once.

  An answer (`:answer`) keeps how it was given (`MishkaAutomation.Resources.Changes.KeepAnswer`),
  and must say what the card asks (`MishkaAutomation.Resources.Validations.AnswerShape`: a refusal
  needs its reason in words). Once it is committed plugins hear it on
  `"automation:decision:answered"` (`MishkaAutomation.Decisions.Answered`), and `:say_then` writes
  what one of them said on the card.

  `MishkaAutomation.Resources.Changes.PutCard` fills them when the wait opens.

  ## The deck

  `:deck_waiting`, `:deck_answered` and `:deck_expired` read the cards of one tab, only those the
  actor may answer (`MishkaAutomation.Resources.Preparations.MayAnswer`: the `waits_for`
  calculation, in the database). The
  Decisions page counts each tab with the same read. With no tenant they read every site's cards,
  for a master on All sites; a site user still reads only their own site's.

  Their arguments narrow the deck (#124): `site_id` and `workflow_id`, the master's site and
  workflow picks (`MishkaAutomation.Resources.Preparations.DeckPicks`; a site user's `site_id` for
  another site reads nothing), `only_urgent`, the cards marked Urgent, and `only_mine`, "Assigned to me" for someone who reads more than
  the cards that name them (`MayAnswer.reads_all?/1`): only those cards.

  ## Who may answer

  `waits_for` (with `person_id`, `person_site_id` and `only_named`) and `hub_lock` (with
  `person_id` and `person_site_id`) are the one rule of `MishkaAutomation.Decisions.Audience` as
  calculations: whether the card waits for the person, and what locks an MCP hub card or a
  card that asks to share a note for them (`MishkaAutomation.Decisions.Audience.hub_lock/1`). The deck filters on the first; every answer, give and
  take back loads both (`MishkaAutomation.Resources.Validations.MayAnswer`).
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [AshOban],
    notifiers: [MishkaAutomation.Resources.Notifiers.CountCards]

  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  changes do
    change MishkaAutomation.Resources.Changes.PutCard, on: [:create]

    change MishkaAutomation.Resources.Changes.KeepAnswer,
      where: [action_is([:answer, :master_answer])]

    change MishkaAutomation.Resources.Changes.TellAnswered,
      where: [action_is([:answer, :master_answer])]
  end

  oban do
    triggers do
      trigger :remind do
        action :remind
        read_action :engine_read
        use_tenant_from_record?(true)

        where expr(
                state == :open and kind == :decision and not is_nil(remind_at) and
                  remind_at <= now()
              )

        queue(:automation)
        scheduler_cron("* * * * *")
        lock_for_update?(false)
        max_attempts(3)
        actor_persister(MishkaAutomation.Engine.Actor)
        worker_module_name(MishkaAutomation.Engine.Workers.Remind)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.Remind)
      end
    end

    scheduled_actions do
      schedule :count_cards, "@reboot" do
        action :count_cards
        queue(:automation)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Engine.Workers.CountCards)
      end
    end
  end

  validations do
    validate MishkaAutomation.Resources.Validations.AnswerShape,
      where: [action_is([:answer, :master_answer])]
  end

  actions do
    action :count_cards do
      description "Puts every site's number of open cards beside the menu entry, once a node starts (`MishkaAutomation.Resources.Notifiers.CountCards.count_all/0`)."

      run fn _input, _context ->
        MishkaAutomation.Resources.Notifiers.CountCards.count_all()
        :ok
      end
    end

    read :deck_waiting do
      multitenancy :allow_global

      argument :site_id, :uuid,
        description: "Only this site's cards; a site user's own site only."

      argument :workflow_id, :uuid, description: "Only this workflow's cards."

      argument :only_mine, :boolean,
        allow_nil?: false,
        default: false,
        description: "Only the cards that name the actor, for someone who reads more."

      argument :only_urgent, :boolean,
        allow_nil?: false,
        default: false,
        description: "Only the cards marked Urgent."

      description "The cards waiting for an answer that the actor may answer, in the deck's order (`MishkaAutomation.Resources.Preparations.DeckOrder`)."
      filter expr(kind == :decision and state == :open)
      prepare MishkaAutomation.Resources.Preparations.MayAnswer
      prepare MishkaAutomation.Resources.Preparations.DeckPicks
      prepare MishkaAutomation.Resources.Preparations.DeckOrder
      pagination keyset?: true, offset?: true, required?: false, default_limit: 50
    end

    read :document_cards do
      description "The waiting MCP hub cards of calls on one record (the decision's `about`, `MishkaAutomation.Hub.Call`) that the actor may answer, oldest first: an editor open on that record answers them in place."

      argument :document_id, :string,
        allow_nil?: false,
        constraints: [max_length: 120],
        description: "The id of the record the calls named."

      filter expr(
               kind == :decision and state == :open and purpose == :hub and
                 fragment("(?->'about'->>'id') = ?", decision, ^arg(:document_id))
             )

      prepare MishkaAutomation.Resources.Preparations.MayAnswer
      prepare build(sort: [inserted_at: :asc, id: :asc], limit: 20)
    end

    read :deck_answered do
      multitenancy :allow_global

      argument :site_id, :uuid,
        description: "Only this site's cards; a site user's own site only."

      argument :workflow_id, :uuid, description: "Only this workflow's cards."

      argument :only_mine, :boolean,
        allow_nil?: false,
        default: false,
        description: "Only the cards that name the actor, for someone who reads more."

      argument :only_urgent, :boolean,
        allow_nil?: false,
        default: false,
        description: "Only the cards marked Urgent."

      description "The answered cards the actor may answer, newest answer first."
      filter expr(kind == :decision and state == :answered)
      prepare MishkaAutomation.Resources.Preparations.MayAnswer
      prepare MishkaAutomation.Resources.Preparations.DeckPicks
      prepare build(sort: [answered_at: :desc, id: :desc])
      pagination keyset?: true, offset?: true, required?: false, default_limit: 20
    end

    read :deck_expired do
      multitenancy :allow_global

      argument :site_id, :uuid,
        description: "Only this site's cards; a site user's own site only."

      argument :workflow_id, :uuid, description: "Only this workflow's cards."

      argument :only_mine, :boolean,
        allow_nil?: false,
        default: false,
        description: "Only the cards that name the actor, for someone who reads more."

      argument :only_urgent, :boolean,
        allow_nil?: false,
        default: false,
        description: "Only the cards marked Urgent."

      description "The cards that ended with no answer (nobody gave one in time, the agent that asked took its question back, or its call can't happen any more, or the extension that asked needs none), that the actor may answer, newest first."

      filter expr(
               kind == :decision and
                 (state in [:expired, :taken_back] or
                    (state == :cancelled and
                       fragment(
                         "(? -> 'gone') IS NOT NULL OR (? -> 'withdrawn') IS NOT NULL",
                         decision,
                         decision
                       )))
             )

      prepare MishkaAutomation.Resources.Preparations.MayAnswer
      prepare MishkaAutomation.Resources.Preparations.DeckPicks
      prepare build(sort: [until: :desc, id: :desc])
      pagination keyset?: true, offset?: true, required?: false, default_limit: 20
    end

    read :deck_stopped do
      description "The cards a run closed with no answer (it was stopped, or it ended another way), that the actor could have answered: the Decisions page says so when one is opened by its address."
      multitenancy :allow_global
      filter expr(kind == :decision and state == :cancelled and not is_nil(run_id))
      prepare MishkaAutomation.Resources.Preparations.MayAnswer
    end

    update :give do
      description "Gives the card to someone else who may answer it; the giver may still answer it."
      require_atomic? false
      validate {TenantContext, require_master: false}
      argument :to_id, :uuid, allow_nil?: false
      argument :note, :string, constraints: [max_length: 500]
      validate attribute_equals(:state, :open)
      validate attribute_equals(:kind, :decision)
      validate MishkaAutomation.Resources.Validations.MayAnswer
      validate MishkaAutomation.Resources.Validations.GivenMayAnswer
      change MishkaAutomation.Resources.Changes.GiveCard
    end

    update :master_give do
      description "Gives the card to someone else who may answer it; the giver may still answer it, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      argument :to_id, :uuid, allow_nil?: false
      argument :note, :string, constraints: [max_length: 500]
      validate attribute_equals(:state, :open)
      validate attribute_equals(:kind, :decision)
      validate MishkaAutomation.Resources.Validations.MayAnswer
      validate MishkaAutomation.Resources.Validations.GivenMayAnswer
      change MishkaAutomation.Resources.Changes.GiveCard
    end

    update :say_then do
      description "Writes what a plugin did with a card's answer into its line of what followed (`MishkaAutomation.Decisions.Answered`)."
      accept [:then_text]
      validate attribute_equals(:state, :answered)
    end

    update :count_waiting do
      description "One more thing waits for the answer of this open card, which says how many do now (`MishkaAutomation.Arrivals`)."
      require_atomic? false
      argument :waiting, :integer, allow_nil?: false, constraints: [min: 1]
      change get_and_lock_for_update()
      validate attribute_equals(:state, :open), before_action?: true
      change MishkaAutomation.Resources.Changes.CountWaiting
    end

    update :remind do
      description "Its reminder came: the people are told again, unless the quiet hours hold it."
      require_atomic? false
      validate attribute_equals(:state, :open)
      change MishkaAutomation.Resources.Changes.Remind
    end

    update :take_back do
      description "The card is only the giver's again."
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate attribute_equals(:state, :open)
      validate present(:given_to_id), message: "This card is not given to anyone."
      validate MishkaAutomation.Resources.Validations.MayAnswer
      validate MishkaAutomation.Resources.Validations.MayTakeBack
      change set_attribute(:given_to_id, nil)
      change set_attribute(:given_by_id, nil)
      change set_attribute(:given_at, nil)
      change set_attribute(:given_note, nil)
    end

    update :master_take_back do
      description "The card is only the giver's again, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate attribute_equals(:state, :open)
      validate present(:given_to_id), message: "This card is not given to anyone."
      validate MishkaAutomation.Resources.Validations.MayAnswer
      validate MishkaAutomation.Resources.Validations.MayTakeBack
      change set_attribute(:given_to_id, nil)
      change set_attribute(:given_by_id, nil)
      change set_attribute(:given_at, nil)
      change set_attribute(:given_note, nil)
    end
  end

  attributes do
    attribute :card_class, :string do
      public? true
      constraints max_length: 80
      description "The kind of card, a key of a `MishkaAutomation.CardClass`."
    end

    attribute :risk_class, :string do
      public? true
      constraints max_length: 80
      description "The key of the `MishkaAutomation.RiskClass` of a step it covers, or nil."
    end

    attribute :title, :string do
      public? true
      constraints max_length: 160
    end

    attribute :asked, {:array, :string} do
      public? true
      allow_nil? false
      default []

      description "Who may answer, as the step named them: `user:<id>`, `role:<role>`, `permission:<name>`."
    end

    attribute :urgent, :boolean do
      public? true
      allow_nil? false
      default false

      description "Whether the step that asks is set to Urgent: the card is marked, and stands before the others in the deck."
    end

    attribute :answer_kind, :atom do
      public? true
      constraints one_of: [:approved, :changes, :rejected, :answered]
    end

    attribute :reason_kind, :atom do
      public? true
      constraints one_of: [:wrong, :not_now, :should_not, :other]
    end

    attribute :answered_where, :atom do
      public? true
      constraints one_of: [:admin, :chat]
    end

    attribute :answered_in, :string do
      public? true
      constraints max_length: 80
      description "The chat platform it was answered in, by its key; empty in the admin."
    end

    attribute :waited_seconds, :integer, public?: true, constraints: [min: 0]

    attribute :then_text, :string do
      public? true
      constraints max_length: 300
      description "What the run did next, in one sentence."
    end

    attribute :given_at, :utc_datetime_usec, public?: true

    attribute :given_note, :string do
      public? true
      constraints max_length: 500
    end

    attribute :remind_at, :utc_datetime_usec, public?: true

    attribute :reminders_sent, :integer do
      public? true
      allow_nil? false
      default 0
      constraints min: 0
    end
  end

  calculations do
    calculate :waits_for, :boolean, MishkaAutomation.Resources.Calculations.WaitsFor do
      public? true

      description "Whether the card waits for the person, by the one rule of `MishkaAutomation.Decisions.Audience`."

      argument :person_id, :uuid, allow_nil?: false
      argument :person_site_id, :uuid

      argument :only_named, :boolean, allow_nil?: false, default: false

      argument :reads_all, :boolean
    end

    calculate :hub_lock, :atom, MishkaAutomation.Resources.Calculations.HubLock do
      public? true

      constraints one_of: [
                    :none,
                    :rights,
                    :master_only,
                    :own,
                    :not_yours,
                    :owner_first,
                    :gone,
                    :kept
                  ]

      description "What keeps the person from answering an MCP hub card, or one that asks to share a note, and from reading its words; `:none` for any other card."

      argument :person_id, :uuid, allow_nil?: false
      argument :person_site_id, :uuid
    end

    calculate :deck_group, :integer, MishkaAutomation.Resources.Calculations.DeckGroup do
      description "Which group of the waiting deck the card stands in for the person, from 1."
      argument :person_id, :uuid, allow_nil?: false
      argument :person_site_id, :uuid
      argument :reads_all, :boolean
    end

    calculate :deck_end,
              :utc_datetime_usec,
              {MishkaAutomation.Resources.Calculations.DeckGroup, ends?: true} do
      description "When the card ends, for one that stands in the deck by its end; nil for any other."
      argument :person_id, :uuid, allow_nil?: false
      argument :person_site_id, :uuid
      argument :reads_all, :boolean
    end

    calculate :run_state,
              :atom,
              expr(if run.state == :succeeded and run.warned, do: :warned, else: run.state) do
      description "The state of the run the card belongs to, `warned` for one that finished with a warning, read with the card; nil for a card of no run."
    end

    calculate :run_of_bot, :boolean, expr(run.started_by_kind == :bot) do
      description "Whether the card's run is a wake of a bot, which was asked something."
    end

    calculate :workflow_archived, :boolean, expr(run.workflow.state == :archived) do
      description "Whether the card's run belongs to an archived workflow, so it can't be answered."
    end

    calculate :run_ended_on, :string, expr(run.ended_on) do
      description "The outcome nothing follows that its run ended on, else nil."
    end

    calculate :run_ended_at, :string, expr(run.current_step_name) do
      description "The name of the step its run ended at."
    end

    calculate :run_reached,
              {:array, :string},
              expr(
                fragment(
                  "(SELECT array_agg(k) FROM jsonb_object_keys(COALESCE(? -> 'steps', '{}'::jsonb)) AS k)",
                  run.data
                )
              ) do
      description "The ids of the steps its run answered so far, for the steps the card said would follow."
    end

    calculate :run_stopped_short,
              :map,
              expr(
                if not is_nil(run.ended_on) do
                  fragment(
                    """
                    (SELECT jsonb_build_object(
                      'from', ?,
                      'edges', d -> 'edges',
                      'steps', (SELECT jsonb_agg(jsonb_build_object('id', s -> 'id', 'name', s -> 'name') ORDER BY at)
                                FROM jsonb_array_elements(d -> 'steps') WITH ORDINALITY AS t(s, at)))
                    FROM (SELECT COALESCE(?, ?) AS d) AS definition)
                    """,
                    run.current_step_id,
                    run.definition,
                    run.version.definition
                  )
                end
              ) do
      description "For a run that ended on an outcome nothing follows: the step it ended at (`from`), and the ids and names of its definition's `steps` with their `edges`, for the steps that did not run."
    end
  end

  relationships do
    belongs_to :given_to, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end

    belongs_to :given_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end
  end
end
