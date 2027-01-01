# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AssistantMessage do
  @moduledoc """
  One message of the talk with the assistant about a document (#323): what a person asked, or what
  the assistant answered. The talk belongs to the document (`document_kind`, the editor kind's key,
  and `document_id`), so everyone who may edit it reads the same one, each question with who asked
  it (`person`).

  ## An answer

  It is kept when its run starts, `working`, and ends once, when the run does (`:run_ended`,
  `:finish`):

    * `done`: it answered; `asks`: it changed nothing and asks a question back;
    * `stopped`: a person stopped it, or it reached a limit of one message;
    * `failed`: a budget held it, the model refused, or its provider failed.

  `text` is what the model wrote, `note` the sentence of a `stopped` or `failed` one. `changed` says
  what landed in the draft, a sentence for each op, written as each change lands and never by the
  model (`MishkaAutomation.Builder.Changed`), and `parts`, as long as it, which part of the draft
  each sentence is about; `to_do` what still stops a publish, computed when it
  ends; `step_ids` the undo steps of the builder it made, one unless a person changed something in
  between; `pictures` the ones a question shows to pick from, and `no_picture` that it looked for one and
  placed none (`MishkaAutomation.Resources.Actions.EndAnswer`); `taken_back` that a person took them back, which the builder's own history forgets when
  the page is closed; `cost` what its model calls cost in US dollars. A draft keeps what landed however
  the answer ends.

  One answer at a time is `working` for a document (`:one_working`).

  ## The door of a run

  `ask` is the page's permission to change the document (`MishkaCmsBuilder.Assistant.ask/3`).
  `MishkaAutomation.Builder.Agent` finds it by the run a call comes from (`:of_run`), so only the
  run this answer started has it, only while the answer is `working`. It is never public.

  ## Who reads and writes

  Whoever may edit the workflow: the workflow area of Automation on their own site and the `editor`
  role in its project, all of Automation, or a master. `MishkaAutomation.AI.Assistant` writes the
  rows (`:say`, `:answer`, `:landed`, `:finish`), the Assistant tab what its page's history says of them
  (`:stands`), and no person and no agent's tool does; whoever
  may edit may clear the talk (`:clear`), but not an answer that is still working.

  ## Real time

  Each write is broadcast on `automation:assistant:<document_id>`
  (`MishkaAutomation.Topics.assistant/1`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  require Ash.Query

  alias MishkaAutomation.Builder.Changed
  alias MishkaAutomation.Builder.Subject.Section
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Agent.SecretShapes

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @areas ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]
  @ended [:done, :asks, :stopped, :failed]
  @longest 4_000

  @doc "How many letters a message may have."
  @spec longest() :: pos_integer()
  def longest, do: @longest

  @doc """
  What a person typed, as it is kept and sent: a secret in it is hidden before anything reads or keeps
  it, the value after a name that reads like one, as in a run's log, and any word shaped like a key. A
  message with nothing in it, or with more than #{@longest} letters, is a sentence that says so.
  """
  @spec words(term()) :: {:ok, String.t()} | {:error, String.t()}
  def words(text) when is_binary(text) do
    text = String.trim(text)

    case String.length(text) do
      0 -> {:error, gettext("Write what you want first.")}
      many when many > @longest -> {:error, too_long()}
      _fits -> {:ok, text |> Lines.received_text() |> without_keys()}
    end
  end

  def words(_text), do: {:error, gettext("Write what you want first.")}

  defp too_long,
    do: gettext("A message holds at most {$most :number} letters.", most: @longest)

  defp without_keys(text) do
    Regex.replace(~r/[^\s"'`,;()<>\[\]]{12,}/u, text, fn word ->
      if SecretShapes.secret_shaped?(word), do: "[hidden]", else: word
    end)
  end

  @doc """
  Keeps what the person `person_id` says about `subject` (its `kind`, `id` and `site_id`): its `text`
  (`words/1`) and the step or the element it is `about`.
  """
  @spec said(
          %{
            required(:kind) => String.t(),
            required(:id) => String.t(),
            required(:site_id) => String.t(),
            optional(atom()) => term()
          },
          String.t(),
          map()
        ) :: {:ok, t()} | {:error, term()}
  def said(subject, person_id, words) do
    about = %{document_kind: subject.kind, document_id: subject.id, person_id: person_id}

    __MODULE__
    |> Ash.Changeset.for_create(:say, Map.merge(words, about),
      tenant: subject.site_id,
      authorize?: false
    )
    |> Ash.create()
  end

  @doc """
  Whether the newest message about the workflow `id` of `site_id` is one `person_id` wrote that nothing
  answered: the sentence a new workflow was started with (`MishkaAutomation.Resources.Changes.KeepWish`),
  which waits for their page to send it. One query.
  """
  @spec waiting?(String.t(), String.t(), String.t()) :: boolean()
  def waiting?(id, site_id, person_id) do
    __MODULE__
    |> Ash.Query.for_read(:of_document, %{
      document_kind: MishkaAutomationWeb.Builder.WorkflowKind.key(),
      document_id: id
    })
    |> Ash.Query.select([:role, :person_id])
    |> Ash.Query.limit(1)
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> case do
      [%{role: :person, person_id: ^person_id}] -> true
      _answered_or_none -> false
    end
  end

  @doc """
  Keeps that what the answers `ids` of `site_id` changed was taken back (`true`), or is there again
  after a redo (`false`). One query.
  """
  @spec stands([String.t()], String.t(), boolean()) :: :ok
  def stands([], _site_id, _taken_back?), do: :ok

  def stands(ids, site_id, taken_back?) do
    __MODULE__
    |> Ash.Query.filter(id in ^ids)
    |> Ash.bulk_update!(:stands, %{taken_back: taken_back?},
      tenant: site_id,
      authorize?: false,
      strategy: :atomic,
      notify?: true
    )

    :ok
  end

  @doc "The answer the run `run_id` of `site_id` was started for, however it stands, or nil. One query."
  @spec of_run(String.t(), String.t()) :: t() | nil
  def of_run(run_id, site_id),
    do:
      __MODULE__
      |> Ash.Query.for_read(:of_run, %{run_id: run_id}, tenant: site_id, authorize?: false)
      |> Ash.read_one!()

  @doc """
  The answer that works for the run `run_id` of `site_id` on a page, a layout, an error page or a component,
  which is what the page editor's assistant works on; nil for any other run. One query, none without a run.
  """
  @spec on_a_page(String.t() | nil, String.t() | nil) :: t() | nil
  def on_a_page(run_id, site_id) when is_binary(run_id) and is_binary(site_id) do
    with %{state: :working, document_kind: kind} = answer <- of_run(run_id, site_id),
         true <- kind in Section.kinds() do
      answer
    else
      _another_run -> nil
    end
  end

  def on_a_page(_run_id, _site_id), do: nil

  postgres do
    table "mishka_automation_assistant_messages"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :person, on_delete: :nilify
      reference :workflow, ignore?: true
    end

    identity_wheres_to_sql one_working: "state = 'working'"

    custom_statements do
      statement :fill_answered_by do
        up MishkaAutomation.Spend.AnsweredBefore.up()
        down "SELECT 1"
      end
    end

    custom_indexes do
      index [:document_kind, :document_id, :id]
      index [:run_id], where: "run_id IS NOT NULL"
      # An account that is deleted leaves its words with no name on them.
      index [:person_id], where: "person_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The messages of the talks of the person's own site."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :of_document do
      description "The talk about one document, the newest message first, a page at a time."
      argument :document_kind, :string, allow_nil?: false
      argument :document_id, :uuid, allow_nil?: false
      pagination keyset?: true, required?: false, default_limit: 20
      filter expr(document_kind == ^arg(:document_kind) and document_id == ^arg(:document_id))
      prepare build(sort: [id: :desc])
    end

    read :of_run do
      description "The answer a run was started for, by its run."
      get? true
      argument :run_id, :uuid, allow_nil?: false
      filter expr(run_id == ^arg(:run_id))
    end

    create :say do
      description "Keeps what a person asked of the assistant."
      accept [:document_kind, :document_id, :person_id, :text, :about]
      change set_attribute(:role, :person)
      change set_attribute(:state, :done)
    end

    create :answer do
      description "Keeps the assistant's answer as its run starts, or at once ended when no run was needed."

      accept [
        :document_kind,
        :document_id,
        :person_id,
        :state,
        :note,
        :run_id,
        :ask,
        :about
      ]

      change set_attribute(:role, :assistant)
    end

    update :landed do
      description "A change of its run landed in the draft: what changed, in words, and the undo step."
      require_atomic? false
      argument :changed, {:array, :string}, allow_nil?: false
      argument :parts, {:array, :map}, allow_nil?: false
      argument :step_id, :uuid

      # A run's calls follow one another, so each finds what the ones before it wrote.
      change fn changeset, _context ->
        %{changed: changed, parts: parts, step_ids: step_ids} = changeset.data
        step_id = Ash.Changeset.get_argument(changeset, :step_id)

        # A call that leaves one out is refused by Ash after the changes ran.
        {changed, parts} =
          (changed ++ List.wrap(Ash.Changeset.get_argument(changeset, :changed)))
          |> Enum.zip(parts ++ List.wrap(Ash.Changeset.get_argument(changeset, :parts)))
          |> Changed.net()
          |> Enum.unzip()

        Ash.Changeset.force_change_attributes(changeset, %{
          changed: changed,
          parts: parts,
          tried: [],
          step_ids: Enum.uniq(step_ids ++ List.wrap(step_id))
        })
      end
    end

    update :drafted do
      description "It wrote to a draft beside the document itself: what changed, in words, and what stood there before."
      require_atomic? false
      argument :changed, {:array, :string}, allow_nil?: false
      argument :draft, :map, allow_nil?: false

      # Written twice, a draft keeps what stood there before the first of them.
      change fn %{data: %{changed: changed, parts: parts, drafts: drafts}} = changeset,
                _context ->
        said = Ash.Changeset.get_argument(changeset, :changed)
        draft = Ash.Changeset.get_argument(changeset, :draft)
        was = Enum.find(drafts, draft, &(&1["draft_id"] == draft["draft_id"]))

        # A draft it made has nothing before it, and stays one it made.
        before = if was["before"] == %{}, do: %{}, else: Map.merge(draft["before"], was["before"])

        kept = %{draft | "before" => before, "after" => Map.merge(was["after"], draft["after"])}

        Ash.Changeset.force_change_attributes(changeset, %{
          changed: changed ++ said,
          parts: parts ++ Enum.map(said, fn _sentence -> %{} end),
          tried: [],
          drafts: Enum.reject(drafts, &(&1["draft_id"] == draft["draft_id"])) ++ [kept]
        })
      end
    end

    update :draft_back do
      description "A person took back what it wrote to one of its drafts."
      require_atomic? false
      argument :draft_id, :uuid, allow_nil?: false

      change fn %{data: %{drafts: drafts}} = changeset, _context ->
        draft_id = Ash.Changeset.get_argument(changeset, :draft_id)

        Ash.Changeset.force_change_attribute(
          changeset,
          :drafts,
          Enum.map(
            drafts,
            &if(&1["draft_id"] == draft_id, do: Map.put(&1, "taken_back", true), else: &1)
          )
        )
      end
    end

    update :refused do
      description "A change of its run was refused: what it was to do and why not. The last try is the one kept."
      accept [:tried]
    end

    update :stands do
      description "What it changed was taken back in the builder, or is there again after a redo."
      accept [:taken_back]
    end

    update :try_out do
      description "Its run tried the draft in the sandbox: what each step did (`MishkaAutomation.Builder.Trial`)."
      accept [:trial]
    end

    update :take_up do
      description "The page of the person who asked was loaded again while it works: the page's new permission for its run."
      accept [:ask]
      change filter(expr(state == :working))
    end

    update :set_apart do
      description "A fix of a changed answer was to do more than read it: what that was, kept in `about` as `apart` (`MishkaAutomation.Builder.AnswerFix`)."
      require_atomic? false
      argument :apart, {:array, :string}, allow_nil?: false

      change fn changeset, _context ->
        about = changeset.data.about || %{}
        lines = List.wrap(Ash.Changeset.get_argument(changeset, :apart))
        apart = Enum.uniq((about["apart"] || []) ++ lines)
        Ash.Changeset.force_change_attribute(changeset, :about, Map.put(about, "apart", apart))
      end
    end

    update :finish do
      description "Its run ended: how, what the model wrote, what is still to do and what it cost."
      require_atomic? false

      accept [
        :state,
        :text,
        :note,
        :tried,
        :next,
        :to_do,
        :cost,
        :pictures,
        :no_picture,
        :answered_by,
        :ended_at
      ]

      validate one_of(:state, @ended)
      change filter(expr(state == :working))
      change set_attribute(:ask, nil)
    end

    action :end_answer do
      description "A run ended (`:run_ended`): the answer it was started for ends as it did (`MishkaAutomation.Resources.Actions.EndAnswer`)."
      argument :signal, MishkaAutomation.Engine.Signals.RunEnded, allow_nil?: false
      run MishkaAutomation.Resources.Actions.EndAnswer
    end

    destroy :clear do
      description "Clears a message of the talk, but not an answer that is still working."
      primary? true
      change filter(expr(state != :working))
    end

    destroy :drop_with_document do
      description "Deletes the talk with the document it is about (`MishkaAutomation.Resources.Changes.DropTalk`)."
    end
  end

  policies do
    bypass [action(:end_answer), signal_in(MishkaAutomation.Engine.Signals, :run_ended)] do
      authorize_if always()
    end

    policy action([
             :of_run,
             :say,
             :answer,
             :landed,
             :drafted,
             :draft_back,
             :refused,
             :try_out,
             :set_apart,
             :take_up,
             :stands,
             :finish,
             :end_answer,
             :drop_with_document
           ]) do
      forbid_if always()
    end

    policy action_type([:read, :destroy]) do
      authorize_if {AccessPermissions, permissions: @areas}
    end

    policy action_type([:read, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type([:read, :destroy]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :editor, through: [:workflow]}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:assistant"
    publish_all :create, [:document_id]
    publish_all :update, [:document_id]
    publish_all :destroy, [:document_id]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :document_kind, :string do
      allow_nil? false
      public? true
      constraints max_length: 120
      description "The key of the editor kind the document is of."
    end

    attribute :document_id, :uuid, allow_nil?: false, public?: true

    attribute :role, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:person, :assistant]
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :working
      constraints one_of: [:working | @ended]
      description "How an answer stands; what a person asked is `done`."
    end

    attribute :text, :string do
      public? true
      constraints max_length: 20_000
      description "What the person asked, or what the model wrote."
    end

    attribute :about, :map do
      public? true

      description "The step, or a page's element, the person had chosen when they asked: its id as `step` and its `name` then. A fix of a changed answer (`MishkaAutomation.Builder.AnswerFix`) names the run that asked as `fixes`, and on its answer what it may not do as `apart`."
    end

    attribute :note, :string do
      public? true
      constraints max_length: 2_000
      description "Why an answer stopped or failed, in a sentence."
    end

    attribute :tried, {:array, :string} do
      allow_nil? false
      public? true
      default []

      description "What it tried last and did not land: what it was to do, then why not, a sentence each."
    end

    attribute :trial, :map do
      public? true

      description "What a try of the draft in the sandbox did, asked for in this message: its `run_id`, `number`, `state` and `steps`, read from the run (`MishkaAutomation.Builder.Trial`)."
    end

    attribute :next, :string do
      public? true
      constraints max_length: 500
      description "What the person can say or do next, when it did not end as they asked."
    end

    attribute :changed, {:array, :string} do
      allow_nil? false
      public? true
      default []
      description "What landed in the draft, a sentence for each op, in order."
    end

    attribute :parts, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description "The part of the draft each sentence of `changed` is about, in its order: its `step`, `group` or `pipe`, or a page's `element`, or nothing for one about none that is left."
    end

    attribute :to_do, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description "What still stops a publish or needs a look: `level`, `message`, `holds` when a publish waits for it, `try` when it waits for the first try in the sandbox, and the `step`, `group` or `pipe` it is on."
    end

    attribute :pictures, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description "The pictures of the media library its question shows to pick from: the `id`, the `name` and the address of the small `thumb` of each."
    end

    attribute :no_picture, :boolean do
      allow_nil? false
      public? true
      default false

      description "Whether it looked for a picture in the media library and placed or showed none."
    end

    attribute :step_ids, {:array, :uuid} do
      allow_nil? false
      public? true
      default []
      description "The undo steps of the builder it made."
    end

    attribute :drafts, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description "The drafts it wrote to beside the document itself: the `kind` and `id` of what each is of, its `draft_id`, what stood there `before` and what `after`, the `name` of a record other than the one it was asked on, and whether a person has `taken_back` it."
    end

    attribute :taken_back, :boolean do
      allow_nil? false
      public? true
      default false
      description "Whether a person took back what it changed."
    end

    attribute :run_id, :uuid, public?: true, description: "The run that answers it."

    attribute :cost, :decimal do
      public? true
      constraints min: 0
      description "What its model calls cost, in US dollars; nil while it works."
    end

    attribute :answered_by, :map do
      allow_nil? false
      public? true
      default %{}

      description "Which model wrote it and what that took, kept as it ended (`MishkaAutomation.Spend.AnsweredBy`)."
    end

    attribute :ended_at, :utc_datetime_usec do
      public? true
      description "When it ended; nil while it works, and for an old one whose run is gone."
    end

    attribute :ask, :string do
      sensitive? true
      constraints max_length: 400
      description "The page's permission for its run to change the document, gone once it ended."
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

    belongs_to :person, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "Who asked."
    end

    belongs_to :workflow, MishkaAutomation.Workflow do
      source_attribute :document_id
      define_attribute? false
      public? true
      description "The workflow the talk is about."
    end
  end

  signals_in do
    from MishkaAutomation.Engine.Signals do
      on :run_ended, :end_answer, delivery: {AshOban.Signals, queue: :automation}
    end
  end

  identities do
    identity :one_working, [:document_kind, :document_id],
      where: expr(state == :working),
      message: "is still working"
  end
end
