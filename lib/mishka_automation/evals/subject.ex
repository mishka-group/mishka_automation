# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Subject do
  @moduledoc """
  What a suite tests (#328): the one thing that is handed an example and answers an outcome. The
  core's is `knowledge.search` (`MishkaAutomation.Knowledge.Eval.Subject`); an extension adds its own
  on `"automation:eval:subjects"` (`MishkaAutomation.Plugins`, the `:eval_subjects` kind):

      defmodule MyShop.Evals.Search do
        use MishkaAutomation.Evals.Subject,
          key: "my_shop.search",
          label: "Shop search",
          summary: "What a customer finds for the words they type.",
          part: :tools,
          repeatable: true

        @impl true
        def suite, do: %{name: "Shop search", proves: "Search finds the right product."}

        @impl true
        def prepare(_suite, _asked), do: {:ok, %{state: MyShop.catalogue(), version: MyShop.version()}}

        @impl true
        def outcome(example, catalogue),
          do: {:ok, %{data: %{products: MyShop.search(catalogue, example.input["words"])}}}
      end

  The runner (`MishkaAutomation.Evals.Runner`) owns the rest: the tries, what a run may cost, their time limit, the
  checks, what is kept, the comparison and the cost.

    * `prepare/2` is called once each time the run's job starts. Its `version` is anything that says
      what is tested (a settings key, a model, a workflow's version): when it differs from the one
      the run began with, the run ends as stopped and a new one begins, so one run never mixes two
      versions. Its `state` is handed to every `outcome/2`; `model` and `about` are kept on the run.
    * `outcome/2` is called once a try, each in a process of its own, so many run at once. An
      outcome's `data` is what the checks read. `{:no_result, sentence}` says this one could not be
      asked and says nothing of the work, and a third element what it spent all the same (`cost`,
      `unpriced` and `open` of an outcome); `{:stop, sentence}` that none can, and ends the run.

  ## Work that takes longer than a try

  A subject whose work goes on by itself, such as an agent on another machine, says `waits: true`. Its
  `outcome/2` starts the work the first time it is asked, answers `{:later, seconds}` and is asked again then,
  with the same `example.asked` (`run_id`, `try`, `tries`). So it finds the work it started, and never starts it
  twice. While work is on, the run holds no process: its job sleeps and comes back.

    * At most `at_once` examples of a run wait at a time, and each counts as the most it may cost.
    * The tries of an example are asked together, also those that ended: answer `{:later, seconds}` for each of
      them until every one is over, so no check reads one twice.
    * `ms` of an outcome says how long the work took, since no try knows.
    * `dropped/1` is called when a run is over and some of its work may still be on: a person stopped it.

  `readers` and `managers` name the permissions of the part it belongs to
  (`MishkaAutomation.Resources.Checks.EvalReach`): an example and its result are read only by a
  person who holds one of `readers`. With none named, the permission of Evals is enough.

  ## Its row on Evals

  A subject has a suite on every site, one row of the Evals page. One that names `step_types/0` has
  one for each workflow that holds such a step instead (`kind: :workflow`), as the core's
  `workflow.steps` does: made while the workflow is there and gone with it. `unready/1` says in two
  or three words what its examples wait for on a site ("no model"), so its row reads "Not checked:
  no model" and no number. `case_form` is the form behind "Add a case"
  (`t:case_form/0`); without one its examples come from its sources alone.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Example

  @typedoc """
  What a run needs before its first example: the `state` every try is handed, the `version` that
  is tested, who it reads as, the model it runs on, and what the page and the reports may say of it.
  """
  @type prepared :: %{
          required(:state) => term(),
          required(:version) => term(),
          optional(:reader_id) => String.t() | nil,
          optional(:model) => String.t() | nil,
          optional(:about) => map()
        }

  @typedoc """
  A gervaz form that writes one example: a resource whose `:save` answers the kept
  `MishkaAutomation.EvalCase` as its `kept`. The page opens it with the suite's `suite_id` and
  `site_id`, and with what its own `defaults/2` answers for the example it edits (nil for a new
  one) and `%{suite: suite, actor: actor}`; `says/0` is the line under the window's title.
  """
  @type case_form :: module()

  @typedoc """
  What one try gave: the data the checks read, and what it cost when it cost something; `unpriced`
  says that a call of it has no full price, so it cost more than `cost`, or nobody knows. `open` says that
  a call was sent and never answered, so nobody says what it cost: the try counts as the most it may
  cost (`worst/2`). `kept` is
  what the example keeps for the tries after it, in `example.kept`. `once` says that this example
  can only give the same again, so its other tries are not asked (read of the first try of an
  example `first_alone?/2` names). `ms` is how long the work took, when that is not how long the try did.
  """
  @type outcome :: %{
          required(:data) => map(),
          optional(:cost) => Decimal.t() | number() | nil,
          optional(:unpriced) => boolean(),
          optional(:open) => boolean(),
          optional(:kept) => map(),
          optional(:once) => boolean(),
          optional(:ms) => non_neg_integer() | nil
        }

  @typedoc """
  What a page shows of an outcome instead of its data: a few lines, each with its name, and the page where the
  work itself is.
  """
  @type shown :: %{
          required(:fields) => [{String.t(), String.t()}],
          optional(:link) => %{label: String.t(), path: String.t()} | nil
        }

  guardedstruct do
    field :part, atom(),
      enforce: true,
      derives:
        "validate(enum=Atom[steps::tools::bots::knowledge::hub::coding::checks::builder::safety])",
      doc: "The part of Automation its suite is listed under (#69)."

    field :work, String.t(),
      default: "work",
      translate: true,
      doc: "What its examples are, in \"On similar work expect…\": questions, posts, calls."

    field :tries, integer(),
      default: 1,
      derives: "validate(integer, min_len=1, max_len=5)",
      doc: "How many times each example runs; it passes when every try passes."

    field :seconds, integer(),
      default: 60,
      derives: "validate(integer, min_len=1, max_len=600)",
      doc: "How long one try may take, its checks included."

    field :at_once, integer(),
      default: 4,
      derives: "validate(integer, min_len=1, max_len=16)",
      doc: "How many tries of one run may be going at a time."

    field :waits, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc:
        "Whether its outcome may come later (`{:later, seconds}`), from work that goes on by itself."

    field :repeatable, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc:
        "Whether the same version gives an example the same result, so an example that did not change is not asked again and keeps its last result."

    field :readers, list(String.t()),
      default: [],
      derives: "validate(list)",
      doc: "The permissions of its part that read an example and its result."

    field :managers, list(String.t()),
      default: [],
      derives: "validate(list)",
      doc: "The permissions of its part that change a suite and its examples."

    field :case_form, module(),
      derives: "validate(atom)",
      doc: "The form that writes one of its examples by hand (`t:case_form/0`)."

    field :stops, list(atom()),
      default: [],
      derives: "validate(list)",
      doc:
        "What a failure of its suite can stop, besides nothing: `:space`, `:publish`. `[:everything]` always stops: nobody may turn it into a warning."

    field :tries_models, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc:
        "Whether its runs ask the model they are asked to try (`%{\"model\" => id}`) with no workflow in between, so its suite is tried on another model as a workflow's is (`c:with_tried/3`)."

    field :by_hand, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc:
        "Whether its suite asks a model only when a person presses it or tries a model with it. The night, \"Run every suite\" and a change leave it out, and nobody may set it otherwise."

    field :provided, boolean(),
      default: true,
      derives: "validate(boolean)",
      doc:
        "Whether every site gets a suite of it by itself; false for one that only has the suites someone makes."

    field :changes, String.t(),
      translate: true,
      doc:
        "What `MishkaAutomation.Evals.changed/2` counts for it (\"new notes\"); a suite of a subject that counts nothing has no setting for it."

    field :span, list(atom()),
      default: [:mishka_cms, :automation_evals, :run],
      derives: "validate(list, not_empty)",
      doc: "The telemetry span of its runs."

    callback :suite,
             [],
             %{
               required(:name) => String.t(),
               optional(:proves) => String.t(),
               optional(:stops) => atom(),
               optional(:runs_on) => :always | :change | :hand,
               optional(:cap) => Decimal.t()
             },
             doc:
               "The first settings of its suite on a site. `cap` is half a dollar a run when left out; it has to hold the dearest example at all its tries (`c:worst/2`), and what the others cost, or that example never runs. One whose examples you ship runs `:hand` first, so no night spends on it before a person said so."

    callback :prepare,
             [suite :: struct(), asked :: map()],
             {:ok, prepared()} | {:error, String.t()},
             doc:
               "Makes ready what a run needs; `asked` is what the run was asked to try. The sentence says why it cannot run."

    callback :outcome,
             [example :: Example.t(), state :: term()],
             {:ok, outcome()}
             | {:no_result, String.t()}
             | {:no_result, String.t(), spent :: map()}
             | {:later, seconds :: pos_integer()}
             | {:stop, String.t()},
             doc: "Runs one example once; `{:later, seconds}` only when it `waits`."

    callback :dropped, [run :: struct()], :ok,
      doc: "The run is over, and nobody waits for the work of its tries any more.",
      optional: true

    callback :shown, [data :: map()], shown(),
      doc: "What a page shows of an outcome, for one whose data says little to a person.",
      optional: true

    callback :checks, [], [Example.Expected.t()],
      doc: "The checks each of its examples has besides its own.",
      optional: true

    callback :first_alone?, [example :: Example.t(), state :: term()], boolean(),
      doc:
        "Whether the first try of `example` runs before its others, which are then handed what it kept.",
      optional: true

    callback :worst, [example :: Example.t(), state :: term()], Decimal.t(),
      doc:
        "The most one try of `example` may cost, in US dollars: what a run with a cap makes room for before it asks.",
      optional: true

    callback :tools, [suite :: struct()], [String.t()] | :all,
      doc:
        "The tools the work of its examples may call, or `:all`: a change of one of them, or of a rule that covers it, asks a run of `suite` (`MishkaAutomation.Evals.AfterChange`). A suite of a workflow needs none: its live steps name them.",
      optional: true

    callback :things,
             [site_id :: String.t(), actor :: map()],
             [
               %{
                 required(:value) => String.t(),
                 required(:label) => String.t(),
                 optional(:workflow_id) => String.t()
               }
             ],
             doc:
               "What a suite someone makes of it is of, as New suite offers it to `actor`: a tool, a prompt. The one picked is the suite's `tests`; one of a workflow names it, and is then read by who may read the workflow. A subject without it has nothing to pick.",
             optional: true

    callback :of, [suite :: struct(), asked :: map()], {:ok, map()} | {:error, String.t()},
      doc:
        "The workflow draft each example of `suite` runs, from what the suite is of (`tests`): its form asks what this draft is started with. Without it each example brings its own.",
      optional: true

    callback :rehearsed,
             [suite :: struct(), asked :: map()],
             {:ok, state :: term()} | {:error, String.t()},
             doc:
               "What `worst/2` needs for `suite`, with nothing made ready: read by a page that says what a run may cost before it is asked.",
             optional: true

    callback :writers, [state :: term()], [String.t()],
      doc:
        "The ids of the models that write what its checks read, for a judge that must be another.",
      optional: true

    callback :input, [input :: map(), context :: map()], {:ok, map()} | {:error, String.t()},
      doc:
        "Checks the input of an example a person or a plugin writes, for `context.site_id`; any map is taken when not given.",
      optional: true

    callback :asks, [input :: map()], String.t(),
      doc: "What an example asks, in the one line a list shows of it.",
      optional: true

    callback :place, [input :: map(), context :: map()], String.t() | nil,
      doc:
        "Where an example is asked, as `context.actor` may read it on `context.site_id`: the name of a memory, of a project.",
      optional: true

    callback :reason, [why :: String.t()], String.t() | nil,
      doc: "The words of a reason of its own that a run was asked for.",
      optional: true

    callback :step_types, [], [String.t()],
      doc:
        "The step types that give a workflow a suite of this subject; the subject has none of its own then.",
      optional: true

    callback :fingerprints,
             [definition :: struct(), workflow :: struct()],
             {:ok, %{optional(String.t()) => String.t()}} | {:error, String.t()},
             doc:
               "What each step of a workflow's built `definition` that asks a model sends it, as a fingerprint a step: a publish tries its examples when one changed.",
             optional: true

    callback :with_tried,
             [draft :: map(), asked :: map(), site_id :: String.t()],
             map(),
             doc:
               "A workflow's `draft` with what a person tries in it: another model (`asked[\"model\"]`, a model's row id, of one `\"job\"` when named) or skills at a version (`\"skills\"`). A suite of a subject without it is tried on neither.",
             optional: true

    callback :jobs, [suite :: struct()], [String.t()],
      doc:
        "The jobs of the site (`MishkaAutomation.ModelJob`) its examples ask, for a suite with no workflow: \"Use it\" gives them the model that was tried (`MishkaAutomation.Evals.UseModel`). Without it nobody puts a model to use from its page.",
      optional: true

    callback :unready, [site_ids :: [String.t()]], %{optional(String.t()) => String.t()},
      doc:
        "The sites its examples cannot be checked on now, each with why in two or three words (\"no model\"), read for all of them at once.",
      optional: true

    callback :remedy, [suite :: struct()], %{label: String.t(), path: String.t()} | nil,
      doc:
        "The page that puts right what keeps its examples from running now, and what its button says; nil when nothing is wrong now, so a new run is what to press.",
      optional: true

    callback :settings_key, [], String.t(),
      doc:
        "A key of the settings in force on this node: as a node starts, a suite whose last run had another key runs again.",
      optional: true

    callback :measured, [run :: struct()], {map(), map()},
      doc: "Measurements and metadata added to the stop event of the run's span.",
      optional: true
  end

  @doc "The span of a run whose subject names none."
  @spec span() :: [atom()]
  def span, do: [:mishka_cms, :automation_evals, :run]

  @doc "The word for a subject's examples when it names none, for the translations."
  @spec work() :: String.t()
  def work, do: gettext("work")
end
