# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType do
  @moduledoc """
  A kind of step a workflow can use: one Jido 3 Action plus the guarded_struct shape of its
  settings (ADR 0004), declared as a guarded_struct contract like every plugin kind
  (`GuardedStruct.Contract`). The core ships the basic ones; an extension adds its own on the
  `"automation:step_types"` event (`MishkaAutomation.Plugins`, kind `:step_types`).

      defmodule MyExtension.StepType.Ping do
        use MishkaAutomation.StepType,
          key: "my_extension.ping",
          label: "Ping a server",
          summary: "Sends one request and reports how long it took.",
          kind: :tool,
          effect: :outside,
          repeat: :keyed,
          outcomes: ["ok"],
          settings: MyExtension.StepType.Ping.Settings

        @impl Jido.Action
        def run(%{settings: settings}, %{site_id: site_id, actor: actor} = context), do: …
      end

  The `use` line also makes the module a `Jido.Action` (named `automation_<key>`) and brings
  `gettext/1` for its run's sentences. Its values are checked when it compiles, a bad one is a
  `CompileError` at the `use` line, and `info/0` returns them with `label` and `summary` translated.

  ## The options

    * `:label`: the name the Builder shows.
    * `:summary`: one sentence on what a step of this type does. (Not `description/0`:
      `Jido.Action` defines that one, for the Action.)

    * `:key`: the name a workflow stores, unique among every step type, such as `"http"` or
      `"my_extension.ping"`. An extension's keys start with its own name and a dot.
    * `:kind`: where it sits in the design's step kinds (`MishkaAutomationWeb.Design.step_kind/1`):
      `:auto`, `:ai`, `:tool`, `:check`, `:human`, `:agent` or `:branch`.
    * `:effect`: what a run of it may change, which the autonomy level reads: `:none` (reads only),
      `:undoable` (changes that can be undone), `:outside` (reaches another system) or
      `:permanent` (cannot be taken back).
    * `:repeat`: what running a step of it a second time does, after a crash, a kill or a
      timeout: `:harmless` (it changes nothing outside the run, so the engine runs it with no
      Durable record and a repeat only gives the same answer again), `:ours` (its effect is a row
      the engine writes once by key), `:keyed` (it sends the step's key, `:key` in its context,
      and needs the receiver to honour it) or `:unsafe` (a repeat may do its effect twice, so a
      step of it is tried once). **Required for a type with an effect** (a `CompileError`
      without it); `nil` when a type with no effect says nothing, and the engine then keeps its
      answer in a Durable record. A step's own value may depend on its settings
      (`c:repeat_of/1`); `repeat/1` reads it. The guide "When a step runs twice" says which to
      pick.
    * `:writes`: the CMS records a run of it may change, each the `<app>:<resource>` part of the
      events their change fires (`"blog:blog_post"`), so the Audit warns when a workflow's step
      changes what its own CMS event trigger listens on (`trigger_loop`,
      `MishkaAutomation.Workflow.Definition.warnings/1`). One that is only ever changed or only
      removed says so (`"blog:comment:update"`, `"blog:comment:destroy"`), so a start on a new
      record is not taken for a loop. A type whose records depend on its
      settings answers `c:writes_for/1` too. `[]` when not given.
    * `:outcomes`: the names its edges may follow, such as `["ok"]` or `["true", "false"]`.
      `"error"` is always possible and never listed. A type whose outcomes depend on its
      settings (a classify step's labels) answers `c:outcomes_of/1` too; `outcomes/2` reads them.
    * `:failures`: the outcomes of `:outcomes` that mean it did not go well, such as
      `["rejected"]` for an approval, so the Builder's failure path offers them and its success
      path the others. `"error"` is always a failure and never listed. `[]` when not given.
    * `:waits`: `true` when a run of it may wait (for a person, a timer); such a step keeps a
      for-each one branch per item, never in the chunk lane. `false` when not given.
    * `:reads_when`: the settings under which a step of it only reads, so its effect is `:none`
      whatever `:effect` says, as `%{setting => [values]}`, `nil` standing for a setting left
      out: an HTTP step reads when its `method` is GET or HEAD
      (`%{method: [nil, "GET", "HEAD"]}`). `%{}` is for a type that always reads but asks an
      address, so the sandbox writes it down. `nil` when not given: every step has `:effect`.
    * `:memory`: `true` when a step of it may run in a memory run (`MishkaAutomation.Memory`, ADR
      0017): it reads only its settings and its run's data, writes no row and never waits for a
      person, so it can run in a task with no database. `false` when not given, so an extension's
      step type opts in by itself; a type whose answer depends on its settings says so with
      `c:memory_of/1`.
    * `:publishes`: `true` when a run of it makes something public (a post, a page), so a decision
      card before it is a Public change (`MishkaAutomation.CardClass`). `false` when not given.
    * `:risk_class`: the key of the `MishkaAutomation.RiskClass` a run of it falls in (a payment,
      a removal for good), so it waits for a person at every level whatever the workflow's level
      (`MishkaAutomation.Trust.Gate`). `nil` when not given.
    * `:sandbox_runs`: `true` when a step of it may really run in a sandbox run, if its author
      picks "Run it for real" in the step's Sandbox chip: a type that can reach a test place of
      its own (a test chat, a test key). `false` when not given: a step with an effect is only
      written down in the sandbox.
    * `:lane`: `:call` for a type that mostly waits for an answer from the network, as an agent for its
      model: its steps then run in a queue of their own (`MishkaAutomation.Engine.Lane`), where a
      step that waits never holds the place of one that works. `:work` when not given.
    * `:family`: the key of the step family (`MishkaAutomation.StepFamily`) whose shelf it sits
      on, such as `"my_extension.seo"`. It wins over the families' `member?/1`; a key no plugin
      registers is a warning and a failing `MishkaAutomation.Test.StepTypeCase` test, and the
      step falls back to `member?/1`, then to "Other steps". `nil` when not given.
    * `:settings`: the guarded_struct module of its settings, or `nil` when it has none. The
      Definition builds a step's settings with it (`MishkaAutomation.Workflow.Definition`), and the
      Builder draws its form from it.

  ## In the sandbox

  A sandbox run (`MishkaAutomation.Engine.Sandbox`) writes down every step with an effect, a web
  request that only reads among them, instead of running it, unless its author picks "Run it for
  real". A step type helps the sandbox with these, each optional:

    * `c:preview/2`: what the step would send, which the run page shows (no secret in it).
    * `c:sample/2`: an output like a real one, so the steps after it read its fields in the
      sandbox as they would in a real run. Without it a written-down step hands on only
      `%{"recorded" => true, "would" => ...}`.
    * `c:sandbox_warnings/2`: what the author should set up before a try, in its own words,
      shown with the sandbox's own warnings (`MishkaAutomation.Engine.Sandbox.Ready`).
    * `:sandbox_runs`: the step may really run in the sandbox when its author asks.

  A Telegram step from an extension:

      defmodule MyExtension.StepType.Telegram do
        use MishkaAutomation.StepType,
          key: "my_extension.telegram",
          label: "Send a Telegram message",
          summary: "Sends a message to a chat.",
          kind: :tool,
          effect: :outside,
          repeat: :unsafe,
          outcomes: ["sent", "blocked"],
          failures: ["blocked"],
          sandbox_runs: true,
          settings: MyExtension.StepType.Telegram.Settings

        @impl MishkaAutomation.StepType
        def preview(settings, _context), do: %{"chat" => settings.chat_id, "text" => settings.text}

        @impl MishkaAutomation.StepType
        def sample(settings, _context), do: %{"message_id" => 1, "chat_id" => settings.chat_id}

        @impl MishkaAutomation.StepType
        def sandbox_warnings(settings, _context) do
          case settings.test_chat_id do
            nil -> [gettext("No test chat is set: Run it for real would send to the real chat.")]
            _set -> []
          end
        end

        @impl Jido.Action
        def run(%{settings: settings}, %{sandbox: true}), do: send_to(settings.test_chat_id, settings)
        def run(%{settings: settings}, _context), do: send_to(settings.chat_id, settings)
      end

  Each step's author picks in its Sandbox chip in the Builder what a sandbox run does with it:
  write it down (the default), answer with an outcome and output they give (any outcome of the
  type, or `"error"` to try the failure path), or run it for real when the type allows. A step
  that really runs in a sandbox sees `sandbox: true` in its context, so it can go to its test
  place.

  ## Running

  The engine runs the Action as one step of a piece, a `Jido.Flow` started with
  `Jido.Durable.start/4` (ADR 0004), or with `Jido.Exec.run/4` and no Durable record when its type
  is harmless to repeat or its effects are ours (`MishkaAutomation.Engine.Piece`), with
  `%{settings: built_settings, input: map}` and a context
  (`MishkaAutomation.Engine.Step.given/2`) that carries:

    * `:run_id`, `:step_id`, `:visit`, and `:key`, the stable `run:step:visit` key a step with an
      outside effect sends so a repeat does nothing; `:scope`, what the key starts with (the
      run's id, or a branch's scope), and `:attempt`, the step's try (1, then one more for each
      retry; the same when a crashed try runs again);
    * `:step_run_id`, the step's run row of this attempt, and `:started_by_kind`, how the run
      started (`:person`, `:schedule`, `:event`, …): what a step that spends names on its usage
      row;
    * `:site_id`, the run's site: the tenant of every read and write the step makes;
    * `:actor`, the person who started the run, with their permissions, or nil for a run nobody
      started. A step acts as them, never as more: pass `tenant: context.site_id, actor:
      context.actor` to every Ash call, so the CMS's policies hold for the step as they hold for
      the person. Both are there for every step, with no query of the step's own; a run whose
      person is gone fails its step instead of handing it no actor. What belongs to one person
      alone, such as their personal notes, is not read as them in a run
      (`MishkaAutomation.Engine.Origin.in_run?/2`);
    * `:origin`, where a write of the step comes from (`MishkaAutomation.Engine.Origin`): a step
      that writes through Ash passes `Origin.opts(context, tenant: ..., actor: ...)`, so the CMS
      event its write fires does not start its own workflow again;
    * `:resume` after a wait, and `:sandbox` in a sandbox run;
    * `:sent_back`, in a round a loop or a person's "ask for changes" sent the step back for: who
      did, what it said and what this step answered before
      (`MishkaAutomation.Engine.Step.sent_back/2`), else nil;
    * `:let`, when a person let the step run on a card that said what it does (`c:card/2`): the
      engine has checked that it still does that, so a step that would ask first asks no second
      time.

  It returns:

    * `{:ok, %{outcome: "ok", output: map}}`: done, follow the edges named `outcome`.
      It may add `log: [%{level: "info", message: text}]`: lines the engine writes in the step's
      log and the run's journal at that level (`debug`, `info`, `warn` or `error`), kept once per
      attempt (`MishkaAutomation.Engine.Lines.step_log/4`); a step never writes them itself. A
      `wait` or a `continue` may carry `log:` too, each line with a `key` of its own, so it is
      written when it happened and kept once however many pieces the step takes.
      A type that says `repeat: :ours` adds `effects: [%{payload: map}]` and performs nothing:
      the engine writes each effect once by the step's key with the step's settle
      (`MishkaAutomation.Effect`) and delivers it once through the type's `c:deliver/2`.
    * `{:ok, %{wait: %{until: DateTime.t()}}}`: wake again at that time.
    * `{:ok, %{wait: %{outside: %{key: text, for: text, until: DateTime.t()}}}}`: wait for an answer
      from outside the run, such as another program's, until that time at the latest
      (`MishkaAutomation.Engine.Outside`); `for` says to people whom it waits for.
    * `{:ok, %{wait: %{decision: map}}}`: stop until a person answers (`MishkaAutomation.Decision`
      in #11); the answer becomes the outcome. Besides `prompt`, `answered_by`, `form` and
      `expires_at` (nil: the workflow's or the site's card time), the decision may say what its
      card on the Decisions page shows (#30), each optional: `title`, `subject`, `body`, `chips`
      (short words from the thing it asks about), `look` (`%{label:, title:, text:}` or
      `code:`, the exact thing the run will use), `next` (`[%{text:, effect:}]`, else read from
      the steps after it), `why` and `card_class` (a key of a `MishkaAutomation.CardClass`).
    * `{:error, reason}`: the step failed; retries follow the step's policy, then `"error"`.
      A failure another try would repeat (a limit it hit, code that does not compile, a feature
      the site turned off) says so with Jido's retry hint, `{:error, %{message: sentence,
      retryable: false}}` (`Jido.Error.retryable?/1`): the step takes `"error"` at once.

  A wait ends the piece: the engine keeps it in its own row, and the next piece calls the step
  again with `:resume` in the context: `%{}` after a timer, the
  person's answer (`%{"answer" => …}`) after a decision, what came from outside, or
  `%{"timeout" => true}` when nobody answered in time.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  use Gettext, backend: MishkaCmsCore.Gettext
  require Ash.Query
  alias MishkaAutomation.{Plugins, Shapes}
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.Tools.Handed

  @typedoc "The design's step kinds."
  @type kind :: :auto | :ai | :tool | :check | :human | :agent | :branch

  @typedoc "What a run of the step may change."
  @type effect :: :none | :undoable | :outside | :permanent

  @typedoc "What running a step of it a second time does."
  @type repeat :: :harmless | :ours | :keyed | :unsafe

  @typedoc "A record of the CMS a step's output holds (`records_of/2`): its id, what a person calls it and since when it is so."
  @type held_record :: %{id: String.t(), label: String.t() | nil, made_at: DateTime.t() | nil}

  guardedstruct using: {__MODULE__, :jido_action}, main_validator: {__MODULE__, :check} do
    field :kind, atom(),
      enforce: true,
      derives: "validate(enum=Atom[auto::ai::tool::check::human::agent::branch])",
      doc: "Where it sits in the design's step kinds (`MishkaAutomationWeb.Design.step_kind/1`)."

    field :effect, atom(),
      enforce: true,
      derives: "validate(enum=Atom[none::undoable::outside::permanent])",
      doc: "What a run of it may change, which the autonomy level reads."

    field :repeat, atom(),
      derives: "validate(optional=[enum=Atom[harmless::ours::keyed::unsafe]])",
      doc: "What running a step of it a second time does, or nil (kept in a Durable record)."

    field :writes, list(String.t()),
      default: [],
      derives: "validate(list)",
      doc: ~s(The CMS records a run of it may change, as `"<app>:<resource>"`.)

    field :outcomes, list(String.t()),
      enforce: true,
      derives: "validate(list, not_empty)",
      doc: ~s(The names its edges may follow; "error" is always possible and never listed.)

    field :failures, list(String.t()),
      default: [],
      derives: "validate(list)",
      doc: "The outcomes that mean it did not go well."

    field :waits, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: "Whether a run of it may wait (for a person, a timer)."

    field :reads_when, map(),
      derives: "validate(optional=[map])",
      doc: "The settings under which a step of it only reads, `%{setting => [values]}`, or nil."

    field :memory, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: "Whether a step of it may run in a memory run (`MishkaAutomation.Memory`)."

    field :publishes, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: "Whether a run of it makes something public (a post, a page)."

    field :words, atom(),
      default: :passes,
      derives: "validate(enum=Atom[ours::outside::passes])",
      doc: """
      Whose words its answer holds (`MishkaAutomation.Guard.Words`, ADR 0100): `:outside` when nobody of the
      site wrote them, `:ours` when it brought its own, `:passes` when it makes them from what it read.
      Whatever it says, what it read keeps its marks.
      """

    field :risk_class, String.t(),
      derives:
        "validate(optional=[string, max_len=80, regex=^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)?$])",
      doc: "The key of the `MishkaAutomation.RiskClass` a run of it falls in, or nil."

    field :family, String.t(),
      derives:
        "validate(optional=[string, max_len=80, regex=^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)?$])",
      doc:
        "The key of the `MishkaAutomation.StepFamily` it sits in, or nil to be claimed by `member?/1`."

    field :sandbox_runs, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: "Whether a step of it may really run in a sandbox run when its author asks."

    field :lane, atom(),
      default: :work,
      derives: "validate(enum=Atom[work::call])",
      doc: "The lane its steps run in (`MishkaAutomation.Engine.Lane`)."

    callback :writes_for, [settings :: struct() | nil], [String.t()],
      optional: true,
      doc: """
      The CMS records a step with these settings may change, as `"<app>:<resource>"`, beside the
      type's `:writes`: a CMS action step names the resource of the action it calls.
      """

    callback :asked_by, [], String.t(),
      optional: true,
      doc: """
      English words people ask for this step by that its label and summary do not say, for the
      builder's Library and an agent's search (`workflows.step_types`): "tell me, let me know" for a
      notification.
      """

    callback :lists, [settings :: struct()], %{String.t() => [String.t()]},
      optional: true,
      doc: """
      The lists of records its output holds, by name, each with the fields a record has, from its
      built settings: `%{"records" => ["id", "title"]}`. The Audit then knows a field no record has,
      inside a loop over the list too. A list it does not name is not judged.
      """

    callback :records_of,
             [settings :: map(), output :: map()],
             [MishkaAutomation.StepType.held_record()],
             optional: true,
             doc: """
             The records of the CMS its `output` holds, from its settings as data: what a check finds in
             one is told by that record, so the same problem is one finding in every run
             (`MishkaAutomation.Evals.Findings`). `made_at` says since when the record is as it was read, and
             is nil for one the step wrote itself. Only what the CMS answered may be named here: never what
             a model or another server says of its own text.
             """

    callback :place?, [settings :: map()], boolean(),
      optional: true,
      doc: """
      Whether the work of a step with these settings has a place of its own where code runs, so the step
      may use a pack of checks of code (`MishkaAutomation.Evals.Packs.of_code?/1`). None without it.
      """

    callback :place_checks, [settings :: map(), output :: map()], [{map(), map()}],
      optional: true,
      doc: """
      What the checks of code said of the work, from the output of a step with a place: each check as a
      step's line has it (`"check"`, its key) with its answer (`MishkaAutomation.Evals.Verdict`) and
      its `:ms`. They ended before the step did, which is why its outcome has them in it:
      `MishkaAutomation.Engine.StepChecks` keeps them beside its own and stops nothing for them.
      """

    callback :reads, [settings :: map()], [String.t()],
      optional: true,
      doc: """
      The paths its settings read beside their `{{path}}` texts, from the settings as data (string
      keys): the list a rule filters, the address a check takes from an earlier step. The Audit
      judges them as any path a step reads.
      A type that has it says that it reads nothing else of the run. One that does not may have read
      anything, so its answer keeps every mark of the run (`MishkaAutomation.Guard.Words`).
      What sent the step back (`:sent_back` of its context) counts as read by a type that asks a model or an
      agent; another one that uses it has no `reads/1`.
      """

    callback :reaches, [settings :: map()], MishkaAutomation.StepType.reaches(),
      optional: true,
      doc: """
      Where what the step sends goes, from its settings as data (string keys), which
      `MishkaAutomation.Guard.Floor` asks when the step read words from outside the site:

        * `:anyone`, as a type that does not have it: an effect outside the site asks a person first;
        * `:own_people`: only people of the site's staff that the step itself names get it, never an address. Its
          level decides, unless the site always asks
          (`MishkaAutomation.Settings.SiteLimits.own_mail_asks?/1`). The type leaves out who is not staff
          (`MishkaAutomation.Guard.Floor.to_staff/2`);
        * `{:address, text}`: it opens this address, as its settings write it (`{{path}}` placeholders
          and all). A step that only reads asks first when words from outside choose the host;
        * `{:sends, paths}`: it only reads, and hands the values at these paths to another server, which
          may take them anywhere. It asks first when one of them is from outside.
      """

    callback :through, [settings :: map()], String.t() | nil,
      optional: true,
      doc: """
      The name of the connection the step's answer comes through, from its settings as data (string keys). A type that
      has it puts `through: name` beside `outcome` and `output` in what `run/2` answers when the site trusts that
      connection and the whole answer came from its own host: its words then count as the site's own
      (`MishkaAutomation.Guard.Trusted`).
      """

    callback :words_of,
             [settings :: map(), output :: term()],
             :ours | :outside | :passes | {:outside, writer :: String.t() | nil},
             optional: true,
             doc: """
             Whose words this answer holds, in place of `:words`, from the settings as data (string keys)
             and the output: "Read an issue" answers `:outside` only when somebody outside wrote in it. With
             `{:outside, writer}` it names who did. Before any run it is asked with `nil` for the output
             (the Audit), and answers what the step may bring.
             """

    callback :typed, [settings :: map()], %{String.t() => MishkaAutomation.Guard.Typed.kind()},
      optional: true,
      doc: """
      The fields of its output that can be only what the step said beforehand, each with its kind
      (`MishkaAutomation.Guard.Typed`): a label out of a list, a yes or no, a number, a date. The engine checks the
      value; such a field carries no mark of words from outside on. The step's `"error"` has none.
      """

    callback :filters, [settings :: map()], [{String.t(), String.t(), map()}],
      optional: true,
      doc: """
      The lists its settings filter, from the settings as data (string keys): the name of the output
      it keeps them under, the path of the list, and what a record must hold as
      `MishkaAutomation.StepType.Helpers.holds?/2` takes it. The assistant and an agent are then told
      how many of the site's records each keeps now (`MishkaAutomation.Builder.Finds`).
      """

    callback :check_settings, [settings :: struct()], :ok | {:error, String.t()},
      optional: true,
      doc: """
      Rules on the built settings that the shape alone cannot say, such as "a question needs a
      form" when two step types share one settings module. The Definition reports the error on
      the step.
      """

    callback :check_site,
             [settings :: struct(), site_id :: String.t()],
             :ok | {:error, String.t()},
             optional: true,
             doc: """
             Rules on the built settings that need the workflow's site's own rows, such as "the judge's
             model is not one of the models it compares". `MishkaAutomation.Workflow.Draft.definition/3`
             asks it when a draft is built for a site (a publish, the Builder's problems) and reports
             the error on the step. It reads as few rows as it can: it runs at every build.
             """

    callback :setup_keys, [context :: map()], [keyword()],
      optional: true,
      doc: """
      The keys of its Setup in the Builder, as `MishkaCmsCoreWeb.Forms.GuardedKeys.keys/1` gives
      them (a `:key_map` field's keys), when the ones drawn from its settings module do not fit: a
      choice from installed plugins or from the site's rows (its connections), or settings the
      compiler fills that a person does not set. `context` holds the workflow's `:site_id` and the
      person's `:actor`.
      """

    callback :labels, [], %{atom() => String.t()},
      optional: true,
      doc: """
      The words of its Setup's fields in the Builder, by the settings field's name:
      `%{url: gettext("Address"), timeout_ms: gettext("Wait at most (ms)")}`. A field it does not
      name is labelled from its name. A person never reads a raw key.
      """

    callback :row_words, [], %{atom() => String.t()},
      optional: true,
      doc: """
      What a row of a list setting must hold, by the setting's name, said when one does not fit:
      `%{labels: gettext("Each label needs a key and what it means.")}`. Without it the Audit
      says which of the row's own fields does not fit.
      """

    callback :setup_note, [], String.t(),
      optional: true,
      doc: """
      One sentence its Setup in the Builder says under its fields: what a person should know before
      they fill them in, such as who sees what the step hands on.
      """

    callback :setup_need,
             [context :: map()],
             {field :: String.t(), sentence :: String.t()} | nil,
             optional: true,
             doc: """
             What the site lacks for a field of its Setup, as the field and a sentence that names what is
             there instead and what the step takes. It stands under the fields until the field holds
             another value. `context` is that of `setup_keys/1`: the `:site_id`, the `:actor` and the
             settings as `:held`. Asked once, when the Setup opens.
             """

    callback :setup_form, [], module(),
      optional: true,
      doc: """
      The gervaz form resource of its Setup in the Builder, when one `:key_map` of keys cannot
      draw it (rows to add and remove). Its form is saved as it is typed
      (`MishkaAutomation.Builder.Typed`); `MishkaAutomation.Builder.StepSetup` is the default. The
      form says what it saves (`MishkaAutomation.Builder.SetupForm`).
      """

    callback :inspector, [], module(),
      optional: true,
      doc: """
      The live component that draws the type's part of the Builder's Step tab, with chips of its own
      before Guard, when its Setup is more than one form
      (`MishkaAutomationWeb.Builder.StepInspector`).
      """

    callback :preview, [settings :: struct() | nil, context :: map()], map(),
      optional: true,
      doc: """
      What a step would send, as a sandbox run writes it down instead of running the step
      (`MishkaAutomation.Engine.Sandbox`): a map with string keys, with no secret. Without it the
      sandbox writes the step's settings, every value under a secret's name hidden.
      """

    callback :dry_check,
             [settings :: struct() | nil, context :: map()],
             MishkaAutomation.StepType.DryCheck.answer(),
             optional: true,
             doc: """
             Whether what a step of a type with an effect would do would be taken, asked in a trial of an eval
             suite in place of doing it (`MishkaAutomation.StepType.DryCheck`, #330): `{:accepts, sentence}`,
             `{:refuses, sentence}` or `{:unknown, sentence}` when only doing it can tell. `context` is the
             one of `run/2`, with the run's data as `:data`; it changes nothing and reaches nothing outside.
             Without it such a step is written down and not checked.
             """

    callback :card, [settings :: struct() | nil, context :: map()], map() | nil,
      optional: true,
      doc: """
      What a step would do, for the card the level gate (or the step's Guard, "Before") opens before
      it (`MishkaAutomation.Engine.Walk`, #310), so a person says yes to values they saw: `body` (the
      values in words, a line each) and `look` (the whole, behind the card's button), and, when they
      say it better than the engine's words, `title`, `prompt` and `answered_by` (who may answer; the
      site's publishers when it names nobody). `handed` is the mark of all the step hands on, secrets
      included (`MishkaAutomation.Tools.Handed.seal/1`): after the yes the step runs only while its
      card still has the same mark, else a new card says so. `context` is the one of `run/2`, with the
      run's data as `:data`. No secret in the words. nil when there is nothing to say: the card then
      names the step only.
      """

    callback :covered, [settings :: struct() | nil, context :: map()], map() | nil,
      optional: true,
      doc: """
      What a step whose type asks a person by itself would change, for the card of an approval before
      it (`MishkaAutomation.Engine.CoveredWrites`, ADR 0061): `tool` and `name`, `lines` (the words its
      own card says), `look` (its `label` and `rows`, the whole of them, a row the words leave out may be
      marked `aside`), `handed` (the mark of them),
      `record` (the id of the record it changes, nil for none, "" for one that has no id of its own) and
      `answered_by` (who may answer its own card). Only who could answer that card and may open that record reads them. The
      yes to that card then counts for the step's own ask while the mark stays the same:
      `run/2` finds it as `context.yes`. nil for a step that changes nothing, cannot run, or whose
      change cannot be told: it asks for itself. `context` is as for `card/2`.
      """

    callback :cannot, [settings :: struct() | nil, context :: map()], String.t() | nil,
      optional: true,
      doc: """
      Why a step cannot run now whoever lets it, as a sentence, or nil when it can: what it calls is
      turned off, never allowed or gone. The engine asks it before it opens the card of the level
      gate or of the step's Guard, and a step that cannot run fails with the sentence, so nobody is
      asked for a yes that changes nothing. `context` holds `:site_id`, `:actor` and the run's
      `:data`. `run/2` still checks the same, since it may change while the card waits.
      """

    callback :sample, [settings :: struct() | nil, context :: map()], map(),
      optional: true,
      doc: """
      An output like a real run's, with string keys, which a step the sandbox writes down hands
      on beside `"recorded"` and `"would"`, so the steps after it read its fields
      (`MishkaAutomation.Engine.Sandbox`). `context` holds the run's data as `:data`.
      """

    callback :need, [], map(),
      optional: true,
      doc: """
      What a site has to set up before a step of the type can work, such as a model key or a mail
      provider: `%{kind: :setup, check:, name:, help:}`, its `check` a `MishkaAutomation.Template.Need`,
      which may answer for what the template's own steps are set to. An `in_sentence` beside them is
      its name inside a sentence: "a model key" in "Needs a model key", where `name` is "A model key".
      Every template with such a step says it on its card and in its setup window, one a person saved
      too.
      """

    callback :sandbox_warnings, [settings :: struct() | nil, context :: map()], [String.t()],
      optional: true,
      doc: """
      What the author should set up before trying a step of it in the sandbox, as sentences, shown
      with the sandbox's own warnings (`MishkaAutomation.Engine.Sandbox.Ready`). `context` holds the
      step's `:sandbox` choice (`"record"`, `"answer"` or `"run"`) and the workflow's `:site_id`.
      """

    callback :outside_closed, [key :: String.t(), site_id :: String.t()], term(),
      optional: true,
      doc: """
      Nobody waits any more for the answer from outside that a step asked for under `key`
      (`MishkaAutomation.Engine.Outside`): its run was stopped, or its branch is not needed. Called
      once, in a job right after, and again only when it raised. Not called when the wait's own time
      came: the step itself hears that.
      """

    callback :outside_told,
             [keys :: [String.t()], site_id :: String.t()],
             %{
               optional(String.t()) => %{
                 required(:text) => String.t(),
                 required(:path) => String.t() | nil,
                 optional(:title) => String.t() | nil,
                 optional(:fix) =>
                   %{path: String.t(), label: String.t(), permissions: [String.t()]} | nil
               }
             },
             optional: true,
             doc: """
             What the page of a run says of the answers from outside it waits for, by their `key`: `text`, who
             has the work now, `title`, what the work is called, and `path`, the page that shows it. `fix`,
             when nobody can have it until a person changes something, is where that is, for whoever has one
             of its `permissions`. Read it all at once: a For each may wait for many. A reader of the run
             reads it, so `text` holds nothing of the work. A message on the run's first topic
             (`MishkaAutomation.Topics.run/1`) has the page ask again.
             """

    callback :output, [], module(),
      optional: true,
      doc: """
      The guarded_struct module of what a step of this type hands to the next step, its
      `output`, which a later step reads by the step's output name. The One step type page shows
      it as code (`MishkaAutomation.StepType.Output`); without it the page says the type does not
      tell. It names every value: the Audit warns about a step that reads one it does not name.
      """

    callback :outputs_of,
             [settings :: map()],
             [MishkaAutomation.StepType.Output.entry()] | :unknown,
             optional: true,
             doc: """
             The values one step of this type hands on besides those of `c:output/0`, from its stored
             settings (a map with string keys, maybe half filled in), when they name them: the fields an
             Extract step reads. "+ Value from a step" offers them and the Audit knows them
             (`MishkaAutomation.StepType.Output.entries/2`). `:unknown` when the settings do not tell, so
             nobody is warned.
             """

    callback :note_text, [output :: map()], String.t() | nil,
      optional: true,
      doc: """
      What a note keeps of an answer of this type, from its `output` (string keys), when a step of it
      keeps its answer (`keep` of its settings, `MishkaAutomation.Knowledge.StepNotes`): the fields an
      Extract step read, a line each. Without it, the output's `text`; nil when there is none.
      """

    callback :card_values, [output :: map()], [{String.t(), term()}],
      optional: true,
      doc: """
      What a card after a step of this type shows of its `output` (string keys), when the card's own words
      name no value of the run (`MishkaAutomation.Decisions.Card`): each value by its name, the ones a person
      judges by first. Without it, a type of the kind `:ai`, `:agent`, `:tool` or `:check` shows its whole
      output but the engine's own notes, and any other type nothing, so the card looks at the step before it.
      """

    callback :timeout_outcome, [settings :: struct() | nil], String.t() | :error,
      optional: true,
      doc: """
      For a step that asks a person: the outcome it ends with when nobody answered in time
      (`%{"timeout" => true}`), or `:error` when it then fails. Its card reads it when it opens,
      so the Decisions page says what follows an ended card (`MishkaAutomation.Decisions.Card`).
      Without it, `"rejected"`.
      """

    callback :repeat_of, [settings :: map()], atom(),
      optional: true,
      doc: """
      What a repeat of one step of this type does, from its stored settings (a map with string
      keys), when it depends on them: an HTTP GET is harmless, a POST to a receiver that ignores
      the key is unsafe. One of the four `:repeat` values; without it, the type's `:repeat`.
      """

    callback :repeat_on, [settings :: map(), site_id :: String.t()], atom(),
      optional: true,
      doc: """
      As `c:repeat_of/1`, when it depends on what the site `site_id` keeps too: a message through
      a channel whose service honours a key. The engine asks it only once a step failed, so it may
      read a row. Where no site is known (the Audit of a draft), `c:repeat_of/1` or the type's
      `:repeat` answers.
      """

    callback :reach_of, [settings :: struct() | map() | nil, site_id :: String.t() | nil], atom(),
      optional: true,
      doc: """
      The widest `:effect` one step of this type can have through what it uses, from its settings
      (built, or stored with string keys): an agent's tools change more than the step itself. A
      card says it of the step (`reach/2`); what the step may do alone still comes from `:effect`
      and from the gate of each thing it uses. Without it, `:none`.
      """

    callback :effect_of,
             [settings :: struct() | map() | nil, site_id :: String.t() | nil],
             atom() | nil,
             optional: true,
             doc: """
             The `:effect` of one step of this type, from its settings (built, or stored with
             string keys), when what it calls says so: a CMS tool that only reads changes nothing,
             though the type may change a record. The level gate reads it
             (`MishkaAutomation.Trust.Gate.of/2`), and so does a card (`effect/3`). It is asked
             before every step, so it reads what is at hand. Without it, or with nil (not known),
             the type's `:effect`.
             """

    callback :outcomes_of, [settings :: struct() | map() | nil], [String.t()],
      optional: true,
      doc: """
      The outcomes of one step of this type, from its settings (built, or stored with string
      keys), when they depend on them: a classify step has one outcome per label. Its edges may
      follow each, and the Builder offers a pipe for each. Without it, the type's `:outcomes`.
      """

    callback :ended_text, [outcome :: String.t(), output :: map()], String.t() | nil,
      optional: true,
      doc: """
      Why a step of this type ended with `outcome`, from its `output` (string keys), as one
      sentence: "The agent stopped at its cap on rounds." A run that ends there because no path
      follows the outcome says it on its page. Without it, or with nil, the page names the outcome.
      """

    callback :memory_of, [settings :: map()], true | {false, String.t()},
      optional: true,
      doc: """
      For a type that says `memory: true`: whether one step of it, by its stored settings (string
      keys), may run in a memory run, or `{false, why}` with the sentence the Audit shows. A type
      whose effects are ours (`repeat: :ours`) may not, whatever it says.
      """

    callback :prepared, [settings :: struct() | nil], term(),
      optional: true,
      doc: """
      For a type that says `memory: true`: work a step of it does once, when its version's memory
      plan is built, instead of in every run (a parsed script). The plain data it answers (no pid,
      no reference, no function) is handed to `run/2` as `params.prepared` in a memory run; a
      durable run hands nothing.
      """

    callback :deliver, [payload :: map(), context :: map()], :ok | {:error, term()},
      optional: true,
      doc: """
      For a type whose effects are ours (`repeat: :ours`): delivers one effect a step of it
      answered (`MishkaAutomation.Effect`), with its `payload` (string keys) and
      `%{site_id:, run_id:, step_run_id:, key:, actor:}`, `key` being the effect's own (the step's
      stable key). It runs in the effect's job, in the transaction that marks it delivered;
      `{:error, why}` tries it again later.
      """

    callback :undelivered, [payload :: map(), context :: map(), why :: String.t()], :ok,
      optional: true,
      doc: """
      For a type whose effects are ours: the last try of one effect failed for the reason `why`, a
      sentence, so the type may say it in what its step handed on. `payload` and the context are
      `c:deliver/2`'s, without `:actor`; it runs in the transaction that marks the effect failed.
      """

    callback :seed, [], map(),
      optional: true,
      doc: """
      The settings a new step of this type starts with in the Builder, with string keys, so a
      step dropped on the canvas is as close to ready as it can be: a question starts with one
      answer field. Without it a new step starts with no settings.
      """
  end

  @doc false
  @spec jido_action(keyword()) :: Macro.t()
  def jido_action(opts) do
    key =
      case Keyword.get(opts, :key) do
        key when is_binary(key) ->
          key

        other ->
          raise ArgumentError,
                "a step type's key is a string written in place, got: #{Macro.to_string(other)}"
      end

    quote do
      use Jido.Action,
        name: unquote("automation_" <> String.replace(key, ".", "__")),
        description: unquote("Mishka Automation step type " <> key),
        schema: Jido.Joi.map()

      use Gettext, backend: MishkaCmsCore.Gettext
    end
  end

  @doc false
  def check(attrs) do
    outcomes = Map.get(attrs, :outcomes, [])
    failures = Map.get(attrs, :failures, [])

    cond do
      not is_list(outcomes) or not Enum.all?(outcomes, &(is_binary(&1) and &1 != "error")) ->
        {:error,
         %{
           field: :outcomes,
           action: :outcomes,
           message: ~s(Outcomes are names other than "error".)
         }}

      not is_list(failures) or not Enum.all?(failures, &(&1 in outcomes)) ->
        {:error,
         %{field: :failures, action: :failures, message: "Failures are among its outcomes."}}

      Map.get(attrs, :effect) not in [nil, :none] and is_nil(Map.get(attrs, :repeat)) ->
        {:error,
         %{
           field: :repeat,
           action: :repeat,
           message:
             "A step type with an effect says what a repeat of it does: " <>
               "repeat: :harmless, :ours, :keyed or :unsafe."
         }}

      true ->
        {:ok, attrs}
    end
  end

  @doc """
  The step types `site_id` may add to a workflow: every one (`MishkaAutomation.Plugins.all/1`)
  but the ones turned off there (`MishkaAutomation.StepTypeSwitch`). A live version that holds one
  turned off keeps running. One query; `nil` (no site) is every step type.
  """
  @spec usable(String.t() | nil) :: [module()]
  def usable(site_id) do
    off = off_keys(site_id)
    Enum.reject(Plugins.all(:step_types), &(Plugins.key(&1) in off))
  end

  @doc """
  The keys of the step types turned off on `site_id`, which a new version may not hold, read as
  the system (one query): each one the site switched off in the Library, and every one a plugin
  brings whose package the site switched off on the Settings page
  (`MishkaAutomation.Settings.Installed.off/1`, read from memory).
  """
  @spec off_keys(String.t() | nil) :: [String.t()]
  def off_keys(nil), do: []

  def off_keys(site_id) do
    switched =
      MishkaAutomation.StepTypeSwitch
      |> Ash.Query.filter(off == true)
      |> Ash.Query.select([:key])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Enum.map(& &1.key)

    Enum.uniq(switched ++ plugin_off(Installed.off(site_id)))
  end

  @doc """
  The plugin that brings the step type `key` when `site_id` switched it off on the Settings page, its
  step types with it: its id and its name; nil while it is on. From memory, no query.
  """
  @spec plugin_off(String.t(), String.t() | nil) :: %{id: String.t(), title: String.t()} | nil
  def plugin_off(key, site_id) do
    with {:ok, module} <- Plugins.fetch(:step_types, key),
         id = plugin_of(module),
         true <- MapSet.member?(Installed.off(site_id), id) do
      %{id: id, title: Installed.title(id)}
    else
      _on -> nil
    end
  end

  defp plugin_off(off) do
    case MapSet.size(off) do
      0 ->
        []

      _some ->
        for module <- Plugins.all(:step_types),
            MapSet.member?(off, plugin_of(module)),
            do: Plugins.key(module)
    end
  end

  # The coding agents are a plugin of their own that ships with this one (`MishkaAutomation.Coding`).
  defp plugin_of(MishkaAutomation.Coding.Step.Session), do: MishkaAutomation.Coding.plugin()
  defp plugin_of(module), do: module |> Application.get_application() |> to_string()

  @doc """
  The outcomes of a step type that mean it did not go well: `"error"`, then its `:failures`.
  """
  @spec failures(t() | map()) :: [String.t()]
  def failures(%{failures: failures}) when is_list(failures), do: ["error" | failures]
  def failures(_info), do: ["error"]

  @doc "Whether a step of `type` that ended on `outcome` did not go well (`failures/1` of its type)."
  @spec fell_short?(String.t(), String.t() | nil) :: boolean()
  def fell_short?(type, outcome) when is_binary(outcome) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> outcome in failures(Plugins.values(module))
      _not_installed -> false
    end
  end

  def fell_short?(_type, _outcome), do: false

  @guide "https://hexdocs.pm/mishka_automation/when-a-step-runs-twice.html"

  @doc """
  The address of the guide "When a step runs twice" (`docs/when-a-step-runs-twice.md`), which the
  Audit and a step's sandbox warnings point to; the one place it is written.
  """
  @spec repeat_guide() :: String.t()
  def repeat_guide, do: @guide

  @doc """
  What a repeat of `step` (a stored step, `%{"type" => key, "settings" => map}`) does: its type's
  `c:repeat_of/1` on its settings when the type has one, else the type's `:repeat`; `:harmless`
  for a type with no effect that says nothing, `:unsafe` for a type that is gone. With the run's
  `site_id`, a type that asks its site (`c:repeat_on/2`) is asked.
  """
  @spec repeat(map(), String.t() | nil) :: repeat()
  def repeat(%{"type" => type} = step, site_id \\ nil) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> repeat_in(module, Map.get(step, "settings") || %{}, site_id)
      :error -> :unsafe
    end
  end

  @typedoc "Where what a step sends goes (`c:reaches/1`)."
  @type reaches :: :anyone | :own_people | {:address, String.t()} | {:sends, [String.t()]}

  @doc "Where what `step` (a stored step) sends goes: its type's `c:reaches/1`, else `:anyone`."
  @spec reaches(map()) :: reaches()
  def reaches(%{"type" => type} = step) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         true <- function_exported?(module, :reaches, 1) do
      module.reaches(Map.get(step, "settings") || %{})
    else
      _says_none -> :anyone
    end
  end

  @doc "The name of the connection the answer of `step` (a stored step) comes through (`c:through/1`), or nil."
  @spec through(map()) :: String.t() | nil
  def through(%{"type" => type} = step) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         true <- function_exported?(module, :through, 1),
         "" <> _name = name when name != "" <- module.through(Map.get(step, "settings") || %{}) do
      name
    else
      _through_none -> nil
    end
  end

  @doc "Why a step of the type `module` cannot run now whoever lets it (`c:cannot/2`), or nil."
  @spec cannot(module(), struct() | nil, map()) :: String.t() | nil
  def cannot(module, settings, context) do
    if function_exported?(module, :cannot, 2), do: module.cannot(settings, context)
  end

  @doc """
  What the step type `module` says on the card a person lets its step run on (`c:card/2`), or nil
  for a type that says nothing. A card with no mark of its own is held to its words.
  """
  @spec card(module(), struct() | nil, map()) :: map() | nil
  def card(module, settings, context) do
    if function_exported?(module, :card, 2),
      do: module.card(settings, context) |> marked()
  end

  @doc "What a step of the type `module` would change, for the card of an approval before it (`c:covered/2`), or nil."
  @spec covered(module(), struct() | nil, map()) :: map() | nil
  def covered(module, settings, context) do
    if function_exported?(module, :covered, 2), do: module.covered(settings, context)
  end

  defp marked(nil), do: nil
  defp marked(%{handed: mark} = card) when is_binary(mark), do: card
  defp marked(card), do: Map.put(card, :handed, Handed.seal(card))

  @doc """
  The effect of `step` (built or stored, with its `settings`) on `site_id` as what it calls says it:
  `c:effect_of/2` of its type `module`, else the type's `:effect`.
  """
  @spec effect(module(), map(), String.t() | nil) :: atom()
  def effect(module, step, site_id) do
    known =
      if function_exported?(module, :effect_of, 2),
        do: step |> settings_of() |> module.effect_of(site_id)

    known || Plugins.values(module).effect
  end

  defp settings_of(%{settings: settings}), do: settings
  defp settings_of(%{"settings" => settings}), do: settings
  defp settings_of(_no_settings), do: nil

  @doc """
  The widest effect `step` (built, with its `type` and `settings`) can have on `site_id` through
  what it uses: `c:reach_of/2` of its type, else `:none`.
  """
  @spec reach(map(), String.t() | nil) :: atom()
  def reach(%{type: type} = step, site_id) do
    case MishkaAutomation.Plugins.fetch(:step_types, type) do
      {:ok, module} ->
        if function_exported?(module, :reach_of, 2),
          do: module.reach_of(Map.get(step, :settings), site_id),
          else: :none

      :error ->
        :none
    end
  end

  defp repeat_in(module, settings, site_id) do
    case is_binary(site_id) and function_exported?(module, :repeat_on, 2) do
      true -> module.repeat_on(settings, site_id)
      false -> repeat_of(module, settings)
    end
  end

  defp repeat_of(module, settings) do
    case function_exported?(module, :repeat_of, 1) do
      true -> module.repeat_of(settings)
      false -> declared(Plugins.values(module))
    end
  end

  defp declared(%{repeat: nil, effect: :none}), do: :harmless
  defp declared(%{repeat: nil}), do: :unsafe
  defp declared(%{repeat: repeat}), do: repeat

  @doc """
  Whether a step of the type `module` is safe to repeat (`repeat: :harmless`), so the engine runs
  it with no Durable record (`MishkaAutomation.Engine.Piece`). A type that is gone, or says
  nothing, is not.
  """
  @spec harmless?(module() | nil) :: boolean()
  def harmless?(nil), do: false
  def harmless?(module), do: Plugins.values(module).repeat == :harmless

  @doc """
  Read wherever a step's outcomes are checked or drawn (the Definition's pipes, a try's
  stand-ins, the sandbox choice, the Builder): for `settings` (built, or stored with string
  keys) the type's `c:outcomes_of/1` when it has one, else its fixed `:outcomes`; `"error"` is
  left out.
  """
  @spec outcomes(module(), struct() | map() | nil) :: [String.t()]
  def outcomes(module, settings) do
    case function_exported?(module, :outcomes_of, 1) do
      true -> module.outcomes_of(settings)
      false -> Plugins.values(module).outcomes
    end
  end

  @doc "What a note keeps of `output`, an answer of the type `module` (`c:note_text/1`), nil when it says nothing."
  @spec note_text(module(), map() | nil) :: String.t() | nil
  def note_text(module, output) do
    case function_exported?(module, :note_text, 1) do
      true -> output |> module.note_text() |> said()
      false -> said(is_map(output) && output["text"])
    end
  end

  @noted ~w(card made usage model fell_back files_read)

  @doc "What a card after a step of the type `module` shows of its `output` (`c:card_values/1`), an empty value left out."
  @spec card_values(module(), map() | nil) :: [{String.t(), term()}]
  def card_values(module, %{} = output) do
    module
    |> handed_on(output, function_exported?(module, :card_values, 1))
    |> filled()
  end

  def card_values(_module, _no_output), do: []

  @doc "The `{name, value}` pairs that hold something."
  @spec filled([{String.t(), term()}]) :: [{String.t(), term()}]
  def filled(pairs), do: Enum.reject(pairs, fn {_name, value} -> value in [nil, "", [], %{}] end)

  defp handed_on(module, output, true), do: module.card_values(output)

  defp handed_on(module, output, false) do
    case Plugins.values(module).kind do
      kind when kind in [:ai, :agent, :tool, :check] ->
        output |> Map.drop(@noted) |> Handed.ordered()

      _it_makes_nothing ->
        []
    end
  end

  defp said(text) when is_binary(text), do: if(String.trim(text) != "", do: text)
  defp said(_none), do: nil

  @doc """
  The good outcomes a step of the type `module` has from its own `settings`, such as a classify
  step's labels; none for a type whose outcomes are the same for every step
  (no `c:outcomes_of/1`). The Builder offers each by its words on a new pipe out of its group.
  """
  @spec own_outcomes(module(), struct() | map() | nil) :: [String.t()]
  def own_outcomes(module, settings) do
    case function_exported?(module, :outcomes_of, 1) do
      true -> module.outcomes_of(settings) -- failures(module.info())
      false -> []
    end
  end

  @doc "Whether some step of the type `key` has a place where code runs (`c:place?/1`)."
  @spec places?(String.t()) :: boolean()
  def places?(key) do
    case Plugins.fetch(:step_types, key) do
      {:ok, module} -> function_exported?(module, :place?, 1)
      :error -> false
    end
  end

  @doc "Whether the work of a step of the type `key` with `settings` has a place where code runs (`c:place?/1`)."
  @spec place?(String.t(), map() | nil) :: boolean()
  def place?(key, settings) do
    with {:ok, module} <- Plugins.fetch(:step_types, key),
         true <- function_exported?(module, :place?, 1) do
      module.place?(Shapes.to_data(settings || %{}))
    else
      _none -> false
    end
  end

  @doc """
  The outcomes of one step of the type `module` that end its run with steps after it not run:
  those that are not among `followed`, the outcomes its edges take, once a good one is followed. With
  only paths for when it did not go well, the other outcomes that mean the same: a last step needs no
  path, but a failure path for one of them says nothing of the rest. None for one that chooses a
  path (its false side may end the run) and one that asks a person (a refusal nothing follows stops
  the run and says so). `MishkaAutomation.Workflow.Definition.warnings/2` warns about them, and the
  engine marks a run that ends on one (`MishkaAutomation.Run`'s `ended_on`).

  A step that says where a run may end (`ends_on`, `MishkaAutomation.Workflow.Step`) is asked about
  its other good outcomes only: a failure marks the run that ends on it by itself.
  """
  @spec unfollowed(module(), struct() | map() | nil, [String.t()], [String.t()] | nil) ::
          [String.t()]
  def unfollowed(module, settings, followed, ends_on \\ nil)

  def unfollowed(module, settings, followed, [_one | _more] = ends_on),
    do: (unfollowed(module, settings, followed) -- failures(Plugins.values(module))) -- ends_on

  def unfollowed(module, settings, followed, _nowhere) do
    info = Plugins.values(module)

    cond do
      info.kind in [:branch, :human] or followed == [] -> []
      followed -- failures(info) == [] -> (info.failures || []) -- followed
      true -> outcomes(module, settings) -- followed
    end
  end

  @doc """
  The CMS records a step of the type `module` with `settings` may change: the type's `:writes`
  and its `c:writes_for/1`, as `"<app>:<resource>"`, with `:update` or `:destroy` after it when
  that is all it does.
  """
  @spec writes(module(), struct() | map() | nil) :: [String.t()]
  def writes(module, settings) do
    own =
      case function_exported?(module, :writes_for, 1) do
        true -> module.writes_for(settings)
        false -> []
      end

    module |> Plugins.values() |> Map.get(:writes, []) |> Kernel.++(own) |> Enum.uniq()
  end

  @doc """
  Whether `step` (a stored step, `%{"type" => key, "settings" => map}`) may run in a memory run:
  its type says `memory: true`, its effects are not ours (`repeat: :ours`, delivered from the
  outbox a memory run has none of) and, when it has `c:memory_of/1`, its settings allow it.
  `false` with the sentence why otherwise; a type that is gone may not.
  """
  @spec memory(map()) :: true | {false, String.t()}
  def memory(%{"type" => type} = step) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> memory_of(module, Plugins.values(module), Map.get(step, "settings") || %{})
      :error -> {false, gettext("Its step type is not installed.")}
    end
  end

  defp memory_of(_module, %{memory: true, repeat: :ours}, _settings),
    do:
      {false,
       gettext(
         "Its effects are delivered after the run from the outbox, which a memory run does not keep: make this workflow durable."
       )}

  defp memory_of(module, %{memory: true}, settings) do
    case function_exported?(module, :memory_of, 1) do
      true -> module.memory_of(settings)
      false -> true
    end
  end

  defp memory_of(_module, _values, _settings),
    do: {false, gettext("Its step type does not run in memory.")}

  @doc "The settings a new step of the type `module` starts with: its `seed/0`, else none."
  @spec seed(module()) :: map()
  def seed(module) do
    case function_exported?(module, :seed, 0) do
      true -> module.seed()
      false -> %{}
    end
  end
end
