# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AgentTurn do
  @moduledoc """
  One turn of an agent step (#260, ADR 0043): one model call and the tool calls it asked for, as
  the step's loop kept it. A long AI task is one step, run one piece a turn, and its turns are
  these rows, so a card that waits for days, a deploy or a restart changes nothing: the next
  piece reads the turns and goes on from the last one.

  It names its run, its step's run row, the step and the visit, and its `turn` (1, 2, …); its
  `key` is `run:step:visit:turn`, written once. `parts` are the turn's messages as
  `AshAi.Transcript.to_parts/2` keeps them (the assistant's text, reasoning and tool calls, and
  each tool's result; the first turn's start with what the step was given to read, a part of the type
  `given`), replayed exactly with `from_parts/1`, so the prompt prefix of the next
  turn is the same bytes and the provider's prompt cache reads it. `calls` says what became of
  each tool call (`started`, then `ran`, `approved`, `failed`, `approved_failed` (a person
  approved it and it failed), `refused`, `denied`, `asked`,
  `capped`, or `uncertain` when the node stopped in it) and, where the CMS keeps receipts, the id of
  the one it kept of it (`receipt`, #341), `pending` the calls that wait for a
  person while the turn is `asking`, and `asked_with` the Durable id of the piece that asked
  (`%{"piece" => id}`): a job of that piece run again keeps the id and opens the card again,
  while the answer wakes a piece with a new id. `text` is what the model wrote, and the tokens and the cost
  are the turn's model call, as its usage row (`MishkaAutomation.Usage`, key
  `run:step:visit:attempt:turn:0`) keeps them. `ran_ms` is the time the turn took, which the step's
  time cap counts (a wait for a person is not counted). `cut` is how many of its calls were cut off before one was
  answered, and `answered_at` when that was.

  ## States

    * `:calling`: the model is being asked, and nothing of the turn is known yet
      (`MishkaAutomation.AI.StepType.Agent.Asked`);
    * `:cut`: that call was cut off, and the model has not been asked again yet;
    * `:tools`: the model asked for tools; the turn is saved before the first of them runs, and
      again once each ran or was refused;
    * `:asking`: a tool waits for a person (`pending`); the step waits on its card;
    * `:answered`: the model answered with no tool: the loop's end.

  ## Writing and reading

  Only the agent step writes one (`:save`, in AshOban's private context, as the engine's other
  writes): an upsert on the key, so a slice run again after a crash writes the same row. A turn
  that waited for a person is saved again once the calls it held are answered. A person reads the
  turns of the runs they may read (`:read`, `:of_step`): the workflow or the run area of
  Automation opens it, on their own site, with the `viewer` role in the run's project, as a
  `MishkaAutomation.StepRun` asks. A person holding all of Automation reads every one of their
  site, and a master any site's by its tenant.

  ## Real time

  Each save is broadcast on `automation:agent:<run_id>` (`MishkaAutomation.Topics.agent/1`), and
  the text of a turn while its model writes it too (`{:agent_text, …}`): One run's Turns tab
  follows it, so the page draws a turn as it is written and kept.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @states [:calling, :cut, :tools, :asking, :answered]
  @readers MishkaAutomation.Usage.readers()

  @doc "The states of a turn."
  @spec states() :: [atom()]
  def states, do: @states

  @doc "The key of one turn: `run:step:visit:turn`."
  @spec key(String.t(), String.t(), pos_integer(), pos_integer()) :: String.t()
  def key(run_id, step_id, visit, turn), do: Enum.join([run_id, step_id, visit, turn], ":")

  postgres do
    table "mishka_automation_agent_turns"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :run, ignore?: true
    end

    custom_indexes do
      index [:run_id, :step_id, :visit, :turn]
      index [:step_run_id], where: "step_run_id IS NOT NULL"
    end
  end

  actions do
    read :read do
      description "The turns of the agent steps of the person's own site."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :of_step do
      description "The turns of one agent step at one visit of a run, in order."
      argument :run_id, :uuid, allow_nil?: false
      argument :step_id, :string, allow_nil?: false
      argument :visit, :integer, allow_nil?: false, default: 1

      filter expr(run_id == ^arg(:run_id) and step_id == ^arg(:step_id) and visit == ^arg(:visit))
      prepare build(sort: [turn: :asc])
    end

    create :save do
      description "The agent step's own: keeps one turn, once by its key."

      accept [
        :key,
        :run_id,
        :step_run_id,
        :step_id,
        :visit,
        :turn,
        :state,
        :parts,
        :text,
        :calls,
        :pending,
        :asked_with,
        :model,
        :fell_back,
        :tokens_in,
        :tokens_out,
        :cache_read,
        :cache_write,
        :cost,
        :cost_from,
        :provider,
        :model_ms,
        :ran_ms,
        :cut,
        :answered_at
      ]

      upsert? true
      upsert_identity :one_key

      upsert_fields [
        :step_run_id,
        :state,
        :parts,
        :text,
        :calls,
        :pending,
        :asked_with,
        :model,
        :fell_back,
        :tokens_in,
        :tokens_out,
        :cache_read,
        :cache_write,
        :cost,
        :cost_from,
        :provider,
        :model_ms,
        :ran_ms,
        :cut,
        :answered_at,
        :updated_at
      ]
    end

    update :forget do
      description "Whoever wrote in a chat asked to be forgotten: what the turn said and called goes, its numbers stay (`MishkaAutomation.Bots.Forget`)."
      accept []
      change set_attribute(:parts, [])
      change set_attribute(:text, nil)
      change set_attribute(:calls, [])
      change set_attribute(:pending, [])
    end

    destroy :take_back do
      description "The agent step's own: the mark of a call that ended with no turn goes."
      filter expr(state == :calling)
    end
  end

  policies do
    bypass [action_type(:read), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    bypass [action([:save, :take_back, :forget]), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action([:save, :take_back, :forget]) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type(:read) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :viewer, through: [:run, :workflow]}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:agent"
    publish :save, [:run_id]
    publish :take_back, [:run_id]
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
      description "What makes the turn one: `run:step:visit:turn`."
    end

    attribute :run_id, :uuid, allow_nil?: false, public?: true
    attribute :step_run_id, :uuid, public?: true
    attribute :step_id, :string, allow_nil?: false, public?: true, constraints: [max_length: 120]

    attribute :visit, :integer,
      allow_nil?: false,
      default: 1,
      public?: true,
      constraints: [min: 1]

    attribute :turn, :integer, allow_nil?: false, public?: true, constraints: [min: 1]

    attribute :state, :atom do
      allow_nil? false
      public? true
      constraints one_of: @states

      description "`calling` (its model is asked), `cut` (that call was cut off), `tools`, `asking` (a tool waits for a person) or `answered` (the loop's end)."
    end

    attribute :parts, {:array, :map} do
      allow_nil? false
      default []
      public? true
      description "The turn's messages as `AshAi.Transcript.to_parts/2` keeps them."
    end

    attribute :text, :string, public?: true, constraints: [max_length: 200_000]

    attribute :calls, {:array, :map} do
      allow_nil? false
      default []
      public? true
      description "Each tool call: its id, tool, arguments, state and a short result."
    end

    attribute :pending, {:array, :map} do
      allow_nil? false
      default []
      public? true
      description "The tool calls that wait for a person while the turn is asking."
    end

    attribute :asked_with, :map do
      public? true

      description "The Durable id of the piece that asked (piece), so a job of it run again opens the card again instead of reading an older answer as this card's."
    end

    attribute :model, :string, public?: true, constraints: [max_length: 200]

    attribute :fell_back, :map do
      public? true

      description "Why the job's own model did not answer (`from`, `why`, `said`); nil when it did."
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

    attribute :cost, :decimal do
      allow_nil? false
      default Decimal.new(0)
      public? true
      constraints min: 0
      description "What the turn's model call cost, in US dollars."
    end

    attribute :cost_from, :atom do
      public? true
      constraints one_of: MishkaAutomation.Usage.cost_from()

      description "Where the cost came from, as its usage row says (`none`: no price is known for its model)."
    end

    attribute :provider, :string do
      public? true
      constraints max_length: 200
      description "The slug of the provider whose model answered."
    end

    attribute :model_ms, :integer do
      public? true
      constraints min: 0
      description "How long the model took to answer."
    end

    attribute :ran_ms, :integer,
      allow_nil?: false,
      default: 0,
      public?: true,
      constraints: [min: 0]

    attribute :cut, :integer do
      allow_nil? false
      default 0
      public? true
      constraints min: 0
      description "How many of the turn's model calls were cut off before one was answered."
    end

    attribute :answered_at, :utc_datetime_usec do
      public? true
      description "When its model answered; nil on a turn that is asked, or kept before this was."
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

    belongs_to :run, MishkaAutomation.Run do
      define_attribute? false
      public? true
      description "The run it is a turn of."
    end
  end

  identities do
    identity :one_key, [:key]
  end
end
