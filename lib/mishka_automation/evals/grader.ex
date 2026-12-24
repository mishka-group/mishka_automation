# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Grader do
  @moduledoc """
  A check: it reads an outcome and says pass, fail, no result or skipped, with one sentence
  (`MishkaAutomation.Evals.Verdict`). An extension adds its own on `"automation:checks"`
  (`MishkaAutomation.Plugins`, the `:checks` kind):

      defmodule MyShop.Checks.InStock do
        use MishkaAutomation.Evals.Grader,
          key: "my_shop.in_stock",
          label: "It is in stock",
          summary: "The first product found can be bought today.",
          settings: MyShop.Checks.InStock.Options

        alias MishkaAutomation.Evals.Verdict

        @impl true
        def grade(%{data: %{"products" => []}}, _options, _context),
          do: Verdict.skipped("Nothing was found.")

        def grade(%{data: %{"products" => [first | _rest]}}, options, _context) do
          case first["stock"] >= options.least do
            true -> Verdict.pass("There are \#{first["stock"]} of it.")
            false -> Verdict.fail("There are \#{first["stock"]} of it.", evidence: %{least: options.least})
          end
        end
      end

  `grade/3` is handed the outcome (its `data` whole, with text keys; what a row keeps of it is
  `MishkaAutomation.Evals.Kept`), the example's options built by the grader's `settings`, and the
  context: `example`, `try`, `site_id`, `suite_id` and `run_id`. It owns its verdict and nothing
  else: a grader that raises, or answers something else, is named in the log and in the verdict,
  "no result", and the run goes on.

  `version` says which reading this is. Give it a new one when the same outcome could now get
  another answer: results read by two versions are never compared. A grader whose reading also
  depends on its options in a way they do not show (a model, a prompt) answers it in `version/1`.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  alias MishkaAutomation.Evals.Verdict

  @typedoc "What a check reads: the outcome's data, with text keys."
  @type read :: %{data: map()}

  guardedstruct do
    field :version, String.t(),
      default: "1",
      derives: "validate(string, not_empty, max_len=80)",
      doc: "Which reading this is; a new one when the same outcome could get another answer."

    field :kind, atom(),
      default: :rule,
      derives: "validate(enum=Atom[rule::judge::verifier])",
      doc: "Plain code, a model that reads rules, or something real that is run."

    field :runs_on, list(atom()),
      default: [:example],
      derives: "validate(list, not_empty)",
      doc: "Where it can be used: on an `:example` of a suite, on a live `:step`."

    field :profiles, list(atom()),
      default: [],
      derives: "validate(list)",
      doc:
        "The sets of a step's checks it is part of, `:light`, `:standard` and `:strict` (`MishkaAutomation.Evals.Profile`)."

    field :pack, String.t(),
      derives: "validate(optional=[string, not_empty, max_len=80])",
      doc:
        "The pack it is in (`MishkaAutomation.Evals.Pack`), on from the lightest of its `profiles`."

    field :security, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc:
        "Whether what it finds takes two people to be marked as known (`MishkaAutomation.Finding`)."

    field :cost, atom(),
      default: :free,
      derives: "validate(enum=Atom[free::model])",
      doc: "Whether reading an outcome costs a model call."

    callback :grade,
             [outcome :: read(), options :: struct() | map(), context :: map()],
             Verdict.answer(),
             doc: "Reads `outcome` and says what it found."

    callback :short, [verdict :: Verdict.t()], String.t() | nil,
      doc: "What it found in two or three words, for a line of a list: \"at 5\".",
      optional: true

    callback :expects, [options :: struct() | map()], String.t(),
      doc:
        "What a good answer has with these options, in one sentence; its summary when not given.",
      optional: true

    callback :names, [options :: [struct() | map()], context :: map()], [[String.t()]],
      doc:
        "What each of the examples' options names, by the names a person knows (the titles of its notes), as `context.actor` may read them on `context.site_id`: read for all of them at once, one list each.",
      optional: true

    callback :held, [step :: map(), verdict :: Verdict.t(), context :: map()], :ask | :wait,
      doc: """
      Its fail holds a live run at `step`, and a person is about to be asked. `:wait` when somebody is
      asked about the same already: the run goes back to its step and waits there for what the step needs
      (`MishkaAutomation.WaitReason`), so only answer it for a step that may run again.
      """,
      optional: true

    callback :answered, [step :: map(), how :: :let_through | :stopped, context :: map()], :ok,
      doc: "The card of a run its fail held was answered.",
      optional: true

    callback :version, [options :: struct() | map()], String.t(),
      doc: "Which reading this is with these options; its `version` when not given.",
      optional: true
  end

  @doc "Which reading `grader` is with `options`."
  @spec version(module(), struct() | map()) :: String.t()
  def version(grader, options) do
    case function_exported?(grader, :version, 1) do
      true -> grader.version(options)
      false -> grader.__contract_values__().version
    end
  end

  @doc "What a good answer has, as `grader` says it with `options`."
  @spec expects(module(), struct() | map()) :: String.t()
  def expects(grader, options) do
    case function_exported?(grader, :expects, 1) do
      true -> grader.expects(options)
      false -> grader.info().summary
    end
  end

  @doc "What `verdict` found in two or three words, or nil when its grader does not say."
  @spec short(module(), Verdict.t()) :: String.t() | nil
  def short(grader, verdict),
    do: if(function_exported?(grader, :short, 1), do: grader.short(verdict))

  @doc "The options of `grader` built from `options` as an example keeps them."
  @spec options(module(), map()) :: {:ok, struct() | map()} | {:error, term()}
  def options(grader, options) do
    case grader.__contract_values__().settings do
      nil -> {:ok, options}
      module -> module.builder(options)
    end
  end

  @doc """
  The options of a check of the step `step_id`: a check about a step (`step` among its options) is
  about the one it is on.
  """
  @spec of_step(module(), map(), String.t()) :: map()
  def of_step(grader, options, step_id) do
    case grader.__contract_values__().settings do
      nil -> options
      module -> if(:step in module.keys(), do: Map.put(options, "step", step_id), else: options)
    end
  end

  @doc "Who speaks in a verdict of `grader`: `:judge` for a model, `:code` for the rest."
  @spec source(module()) :: :judge | :code
  def source(grader),
    do: if(grader.__contract_values__().kind == :judge, do: :judge, else: :code)
end
