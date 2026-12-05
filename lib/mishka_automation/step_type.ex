# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType do
  @moduledoc """
  A kind of step a workflow can use: one Jido 3 Action plus the guarded_struct shape of its
  settings (ADR 0004). The core ships the basic ones (`MishkaAutomation.StepTypes.Core`); an
  extension adds its own on the `"automation:step_types"` event (`MishkaAutomation.StepTypes`).

      defmodule MyExtension.StepTypes.Ping do
        use MishkaAutomation.StepType,
          key: "my_extension.ping",
          kind: :tool,
          effect: :outside,
          outcomes: ["ok"],
          settings: MyExtension.StepTypes.Ping.Settings

        @impl MishkaAutomation.StepType
        def label, do: gettext("Ping a server")

        @impl MishkaAutomation.StepType
        def summary, do: gettext("Sends one request and reports how long it took.")

        @impl Jido.Action
        def run(%{settings: settings}, context), do: …
      end

  ## The options

    * `:key`: the name a workflow stores, unique among every step type, such as `"http"` or
      `"my_extension.ping"`. An extension's keys start with its own name and a dot.
    * `:kind`: where it sits in the design's step kinds (`MishkaAutomationWeb.Design.step_kind/1`):
      `:auto`, `:ai`, `:tool`, `:check`, `:human`, `:agent` or `:branch`.
    * `:effect`: what a run of it may change, which the autonomy level reads: `:none` (reads only),
      `:undoable` (changes that can be undone), `:outside` (reaches another system) or
      `:permanent` (cannot be taken back).
    * `:outcomes`: the names its edges may follow, such as `["ok"]` or `["true", "false"]`.
      `"error"` is always possible and never listed.
    * `:failures`: the outcomes of `:outcomes` that mean it did not go well, such as
      `["rejected"]` for an approval, so the Builder's failure path offers them and its success
      path the others. `"error"` is always a failure and never listed. `[]` when not given.
    * `:waits`: `true` when a run of it may wait (for a person, a timer); such a step keeps a
      for-each one branch per item, never in the chunk lane. `false` when not given.
    * `:publishes`: `true` when a run of it makes something public (a post, a page), so a decision
      card before it is a Public change (`MishkaAutomation.CardClasses`). `false` when not given.
    * `:settings`: the guarded_struct module of its settings, or `nil` when it has none. The
      Definition builds a step's settings with it (`MishkaAutomation.Workflow.Definition`), and the
      Builder draws its form from it.

  ## Running

  The engine runs the Action as one step of a piece, a `Jido.Flow` started with
  `Jido.Durable.start/4` (ADR 0004), with `%{settings: built_settings, input: map}` and a context that carries `:run_id`, `:step_id`, `:visit` and `:key`, the stable
  `run:step:visit` key a step with an outside effect sends so a repeat does nothing. It returns:

    * `{:ok, %{outcome: "ok", output: map}}`: done, follow the edges named `outcome`.
    * `{:ok, %{wait: %{until: DateTime.t()}}}`: wake again at that time.
    * `{:ok, %{wait: %{decision: map}}}`: stop until a person answers (`MishkaAutomation.Decision`
      in #11); the answer becomes the outcome. Besides `prompt`, `answered_by`, `form` and
      `expires_at` (nil: the workflow's or the site's card time), the decision may say what its
      card on the Decisions page shows (#30), each optional: `title`, `subject`, `body`, `chips`
      (short words from the thing it asks about), `look` (`%{label:, title:, text:}` or
      `code:`, the exact thing the run will use), `next` (`[%{text:, effect:}]`, else read from
      the steps after it), `why` and `card_class` (a key of `MishkaAutomation.CardClasses`).
    * `{:error, reason}`: the step failed; retries follow the step's policy, then `"error"`.

  A wait ends the piece: the engine keeps it in its own row, and the next piece calls the step
  again with `:resume` in the context: `%{}` after a timer, the
  person's answer (`%{"answer" => …}`) after a decision, or `%{"timeout" => true}` when nobody
  answered in time.
  """

  @typedoc "The design's step kinds."
  @type kind :: :auto | :ai | :tool | :check | :human | :agent | :branch

  @typedoc "What a run of the step may change."
  @type effect :: :none | :undoable | :outside | :permanent

  @typedoc "What `info/1` says about a step type."
  @type info :: %{
          key: String.t(),
          kind: kind(),
          effect: effect(),
          outcomes: [String.t()],
          failures: [String.t()],
          waits: boolean(),
          publishes: boolean(),
          settings: module() | nil,
          module: module(),
          label: String.t(),
          summary: String.t()
        }

  @kinds [:auto, :ai, :tool, :check, :human, :agent, :branch]
  @outcomes_error "step type outcomes must be names other than \"error\""
  @key_format ~r/^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)?$/
  @effects [:none, :undoable, :outside, :permanent]

  @doc "The name the Builder shows."
  @callback label() :: String.t()

  @doc """
  One sentence on what a step of this type does. (Not `description/0`: `Jido.Action` defines that
  one, for the Action.)
  """
  @callback summary() :: String.t()

  @doc """
  Rules on the built settings that the shape alone cannot say, such as "a question needs a form"
  when two step types share one settings module. The Definition reports the error on the step.
  """
  @callback check_settings(settings :: struct()) :: :ok | {:error, String.t()}

  @doc """
  The keys of its Setup in the Builder, as `MishkaCmsCoreWeb.Forms.GuardedKeys.keys/1` gives them
  (a `:key_map` field's keys), when the ones drawn from its settings module do not fit: a choice
  from installed plugins or from the site's rows (its connections), or settings the compiler fills
  that a person does not set. `context` holds the workflow's `:site_id` and the person's `:actor`.
  """
  @callback setup_keys(context :: map()) :: [keyword()]

  @doc """
  The words of its Setup's fields in the Builder, by the settings field's name:
  `%{url: gettext("Address"), timeout_ms: gettext("Wait at most (ms)")}`. A field it does not name
  is labelled from its name. A person never reads a raw key.
  """
  @callback labels() :: %{atom() => String.t()}

  @doc """
  The gervaz form resource of its Setup in the Builder, when one `:key_map` of keys cannot draw
  it (rows to add and remove). Its form is saved as it is typed
  (`MishkaAutomation.Builder.Typed`); `MishkaAutomation.Builder.StepSetup` is the default.
  """
  @callback setup_form() :: module()

  @doc """
  What a step would send, as a sandbox run writes it down instead of running the step
  (`MishkaAutomation.Engine.Sandbox`): a map with string keys, with no secret. Without it the
  sandbox writes the step's settings, every value under a secret's name hidden.
  """
  @callback preview(settings :: struct() | nil, context :: map()) :: map()

  @doc """
  The guarded_struct module of what a step of this type hands to the next step, its `output`, which
  a later step reads by the step's output name. The One step type page shows it as code
  (`MishkaAutomation.StepType.Output`); without it the page says the type does not tell.
  """
  @callback output() :: module()

  @doc """
  The settings a new step of this type starts with in the Builder, with string keys, so a step
  dropped on the canvas is as close to ready as it can be: a question starts with one answer
  field. Without it a new step starts with no settings.
  """
  @callback seed() :: map()

  @doc false
  @callback __step_type__() :: map()

  @optional_callbacks seed: 0,
                      check_settings: 1,
                      setup_keys: 1,
                      labels: 0,
                      setup_form: 0,
                      preview: 2,
                      output: 0

  defmacro __using__(opts) do
    %{
      key: key,
      kind: kind,
      effect: effect,
      outcomes: outcomes,
      failures: failures,
      settings: settings,
      waits: waits,
      publishes: publishes
    } = check_options!(opts)

    action_name = "automation_" <> String.replace(key, ".", "__")

    quote do
      @behaviour MishkaAutomation.StepType

      use Jido.Action,
        name: unquote(action_name),
        description: unquote("Mishka Automation step type " <> key),
        schema: Jido.Joi.map()

      use Gettext, backend: MishkaCmsCore.Gettext

      @impl MishkaAutomation.StepType
      def __step_type__ do
        %{
          key: unquote(key),
          kind: unquote(kind),
          effect: unquote(effect),
          outcomes: unquote(outcomes),
          failures: unquote(failures),
          settings: unquote(settings),
          waits: unquote(waits),
          publishes: unquote(publishes)
        }
      end
    end
  end

  @doc """
  Checks the options of `use MishkaAutomation.StepType`, raising `ArgumentError` on a bad one, so a
  bad declaration fails the build.
  """
  @spec check_options!(keyword()) :: map()
  def check_options!(opts) do
    options = %{
      key: Keyword.fetch!(opts, :key),
      kind: Keyword.fetch!(opts, :kind),
      effect: Keyword.fetch!(opts, :effect),
      outcomes: Keyword.fetch!(opts, :outcomes),
      failures: Keyword.get(opts, :failures, []),
      settings: Keyword.get(opts, :settings),
      waits: Keyword.get(opts, :waits, false),
      publishes: Keyword.get(opts, :publishes, false)
    }

    key!(options.key)
    kind!(options.kind)
    effect!(options.effect)
    outcomes!(options.outcomes)
    failures!(options.failures, options.outcomes)
    options
  end

  defp key!(key) when is_binary(key), do: key!(key, Regex.match?(@key_format, key))

  defp key!(key), do: refuse!(bad_key(key))

  defp key!(_key, true), do: :ok
  defp key!(key, false), do: refuse!(bad_key(key))

  defp bad_key(key), do: ~s(step type key must be like "http" or "ext.name", got #{inspect(key)})

  defp kind!(kind) when kind in @kinds, do: :ok

  defp kind!(kind),
    do: refuse!("step type kind must be one of #{inspect(@kinds)}, got #{inspect(kind)}")

  defp effect!(effect) when effect in @effects, do: :ok

  defp effect!(effect),
    do: refuse!("step type effect must be one of #{inspect(@effects)}, got #{inspect(effect)}")

  defp outcomes!([_ | _] = outcomes),
    do: outcomes!(outcomes, Enum.all?(outcomes, &is_binary/1) and "error" not in outcomes)

  defp outcomes!(_outcomes), do: refuse!(@outcomes_error)

  defp outcomes!(_outcomes, true), do: :ok
  defp outcomes!(_outcomes, false), do: refuse!(@outcomes_error)

  defp failures!(failures, outcomes) when is_list(failures) do
    case failures -- outcomes do
      [] -> :ok
      other -> refuse!("step type failures must be among its outcomes, got #{inspect(other)}")
    end
  end

  defp failures!(failures, _outcomes),
    do: refuse!("step type failures must be a list of outcomes, got #{inspect(failures)}")

  @spec refuse!(String.t()) :: no_return()
  defp refuse!(message), do: raise(ArgumentError, message)

  @doc "Whether `module` is a step type."
  @spec step_type?(module()) :: boolean()
  def step_type?(module) when is_atom(module) do
    Code.ensure_loaded?(module) and function_exported?(module, :__step_type__, 0)
  end

  def step_type?(_module), do: false

  @doc """
  The outcomes of a step type that mean it did not go well: `"error"`, then its `:failures`. A
  step type made before the option, or a map without it, has `"error"` alone.
  """
  @spec failures(info() | map()) :: [String.t()]
  def failures(%{failures: failures}) when is_list(failures), do: ["error" | failures]
  def failures(_info), do: ["error"]

  @doc "The settings a new step of the type `module` starts with: its `seed/0`, else none."
  @spec seed(module()) :: map()
  def seed(module) do
    case function_exported?(module, :seed, 0) do
      true -> module.seed()
      false -> %{}
    end
  end

  @doc "Everything about one step type, with its label and description in the current locale."
  @spec info(module()) :: info()
  def info(module) do
    module.__step_type__()
    |> Map.merge(%{module: module, label: module.label(), summary: module.summary()})
  end
end
