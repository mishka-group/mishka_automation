# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeKind do
  @moduledoc """
  What a pipe of the Builder is: always taken, taken when a condition holds, the success or the
  failure path of its group's last step, or a loop back. The pipe stores its kind's key
  (`MishkaAutomation.Workflow.Draft.Pipe` `kind`) and its tone, which only the kind writes; every
  kind compiles to the `on`, `condition`, `max_visits` and `at_cap` the engine already runs, so
  the engine never sees a kind.

  The core's are `always`, `condition`, `success`, `failure` and `loop`; an extension adds its own
  on `"automation:pipe_kinds"` (`MishkaAutomation.Plugins`), such as "Otherwise" or "On timeout",
  with one hook and one module:

      defmodule MyExtension.PipeKinds.Otherwise do
        use MishkaAutomation.PipeKind,
          key: "my_extension.otherwise",
          label: "Otherwise",
          summary: "A run takes it when no other pipe of the group fits.",
          tone: "plain",
          icon: "chevr"

        @impl true
        def offered?(_pipe, ctx), do: ctx[:back?] != true

        @impl true
        def apply(_pipe, _params, _ctx), do: {:ok, %{}}

        @impl true
        def badge(_pipe, _ctx), do: nil
      end

  The values are checked when the kind compiles, and its text is translated by `info/0`
  (`GuardedStruct.Contract`).

  A kind may also say its own menu and History words (`make_words`, `made_words`), be a kind for a
  pipe that goes back as the loop is (`back?`), and offer the Pipe tab's outcome select
  (`outcomes/1`); `make_words/1`, `made_words/1`, `back?/1` and `outcomes/2` read them with the
  builder's defaults for a kind that leaves them out. Its tone is one of the four the workflow kind
  draws.

  `ctx` is what the Builder knows about the pipe where it stands:

    * `:back?`: the pipe goes back to a group a run already passed (a loop's place).
    * `:outcomes`: the outcomes of its group's last step, `"error"` among them.
    * `:failures`: those of them that mean it did not go well (`MishkaAutomation.StepType.failures/1`).
    * `:labels`: the words of each outcome, by its name, for a badge ("If approved").
    * `:step_ids`: the ids of the draft's steps, for a kind that reads a condition.
    * `:document`, `:site_id` and `:actor`, for a plugin kind that reads more.

  The core kinds and what they share:

  | Kind | Writes | Tone | Badge with no name |
  |---|---|---|---|
  | `always` | nothing | `plain` | none |
  | `condition` | `condition` | `ok` | the condition's line, at most 28 letters |
  | `success` | `on`, a good outcome (the first by default) | `ok` | "If approved", "If it works" |
  | `failure` | `on`, a failing outcome (the step type's own first, else `error`) | `no` | "If rejected", "If it fails" |
  | `loop` | `max_visits`, `at_cap` | `loop` | "Go back, max 2" |

  Every kind's pipe is one the engine already runs: `on`, `condition` and `max_visits` are what
  `MishkaAutomation.Workflow.Draft` compiles. The words of an outcome on a badge are `words/2`,
  the good and the failing outcomes of a pipe's place `good/1` and `failing/1`, and the kind a
  stored pipe without one is read as `read_kind/2`.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  @typedoc "What the Builder knows about a pipe where it stands; see the moduledoc."
  @type ctx :: %{
          optional(:back?) => boolean(),
          optional(:outcomes) => [String.t()],
          optional(:failures) => [String.t()],
          optional(:labels) => %{String.t() => String.t()},
          optional(:step_ids) => [String.t()],
          optional(:document) => map(),
          optional(:site_id) => String.t() | nil,
          optional(:actor) => map() | nil
        }

  @typedoc "The pipe's fields a kind writes; a key left out is cleared."
  @type fields :: %{
          optional(:on) => String.t() | nil,
          optional(:condition) => map() | nil,
          optional(:max_visits) => pos_integer() | nil,
          optional(:at_cap) => String.t() | nil
        }

  guardedstruct gettext: MishkaCmsCore.Gettext do
    field :key, String.t(),
      enforce: true,
      derives: "validate(string, regex=^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)?$)",
      doc: "Unique among pipe kinds; an extension's starts with its own name and a dot."

    field :label, String.t(),
      enforce: true,
      translate: true,
      doc: ~s[The words of its place in the Pipe tab's switch, such as "Failure path".]

    field :summary, String.t(),
      enforce: true,
      translate: true,
      doc: "One sentence on when a run takes such a pipe."

    field :settings, module(),
      doc: "The guarded_struct module of its own fields, drawn as the Pipe tab's form, or nil."

    field :tone, String.t(),
      enforce: true,
      derives: "validate(enum=String[plain::ok::no::loop])",
      doc: "Its tone: `plain`, `ok`, `no` or `loop`."

    field :icon, String.t(),
      enforce: true,
      derives: "validate(string, not_empty)",
      doc: """
      The name of its icon (`MishkaAutomationWeb.Design.Icons`): a loop's badge, and an extension
      kind's, show it before the words; the others show the pipe's diamond.
      """

    field :make_words, String.t(),
      translate: true,
      doc:
        ~s[The right-press menu's words for making a pipe this kind: "Make it the failure path". "Make it: <its label>" when not given.]

    field :made_words, String.t(),
      translate: true,
      doc:
        ~s[The History's words once a pipe was made this kind: "Made it the failure path". "Made it: <its label>" when not given.]

    field :back?, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: """
      Whether it is a kind for a pipe that goes back to a group a run already passed, as the loop
      is: such a kind is the only one offered for a pipe back, never for one forwards, and the
      right-press menu leaves it out (a pipe back is drawn with "Add a loop").
      """

    callback :offered?, [pipe :: map(), ctx :: ctx()], boolean(),
      doc: """
      Whether a pipe may be made this kind where it stands: a loop only for a pipe that goes back,
      the success and failure paths only when the group's last step has outcomes to choose from.
      """

    callback :apply,
             [pipe :: map(), params :: map(), ctx :: ctx()],
             {:ok, fields()} | {:error, String.t()},
             doc: """
             The fields the pipe takes as this kind, from the pipe as it is and the Pipe tab's `params`,
             starting from good defaults (the first good outcome, `error`, a condition the pipe already had);
             or the sentence that says why it cannot.
             """

    callback :badge, [pipe :: map(), ctx :: ctx()], String.t() | nil,
      doc: "The words on the pipe's badge when it has no name of its own, or nil for none."

    callback :outcomes, [ctx :: ctx()], [String.t()],
      doc: """
      The outcomes the Pipe tab's "When the step before it ends" select offers for this kind where
      the pipe stands (`ctx`), as the success and the failure paths do; none hides the select.
      """,
      optional: true
  end

  @badge 28

  @doc ~s[`kind`'s `make_words`, else "Make it: <its label>".]
  @spec make_words(module()) :: String.t()
  def make_words(kind) do
    case kind.info() do
      %{make_words: nil, label: label} -> gettext("Make it: %{kind}", kind: label)
      %{make_words: words} -> words
    end
  end

  @doc ~s[`kind`'s `made_words`, else "Made it: <its label>".]
  @spec made_words(module()) :: String.t()
  def made_words(kind) do
    case kind.info() do
      %{made_words: nil, label: label} -> gettext("Made it: %{kind}", kind: label)
      %{made_words: words} -> words
    end
  end

  @doc "Whether `kind` is a kind for a pipe that goes back."
  @spec back?(module()) :: boolean()
  def back?(kind), do: kind.info().back?

  @doc "`kind`'s `outcomes/1` for `ctx`, else none."
  @spec outcomes(module(), ctx()) :: [String.t()]
  def outcomes(kind, ctx) do
    case Code.ensure_loaded?(kind) and function_exported?(kind, :outcomes, 1) do
      true -> kind.outcomes(ctx)
      false -> []
    end
  end

  @doc """
  The words of an outcome on a pipe's badge: "If approved", "If it fails" for `error`, "If it
  works" for `ok`; an outcome named nowhere reads from its name ("If out of stock"). `labels`
  (the `:labels` of a kind's ctx) wins when it names the outcome.
  """
  @spec words(String.t() | nil, map()) :: String.t()
  def words(outcome, labels \\ %{})

  def words(outcome, labels) when is_map_key(labels, outcome), do: Map.fetch!(labels, outcome)
  def words("error", _labels), do: gettext("If it fails")
  def words("ok", _labels), do: gettext("If it works")
  def words("approved", _labels), do: gettext("If approved")
  def words("rejected", _labels), do: gettext("If rejected")
  def words("changes", _labels), do: gettext("If changes are asked")
  def words("answered", _labels), do: gettext("If answered")
  def words("timed_out", _labels), do: gettext("If it times out")
  def words("healthy", _labels), do: gettext("If healthy")
  def words("unhealthy", _labels), do: gettext("If unhealthy")
  def words("true", _labels), do: gettext("If true")
  def words("false", _labels), do: gettext("If false")
  def words(nil, _labels), do: gettext("If it works")

  def words(outcome, _labels),
    do: gettext("If %{outcome}", outcome: String.replace(outcome, "_", " "))

  @doc "The outcomes of a pipe's place that mean its step went well, in the step type's order."
  @spec good(map()) :: [String.t()]
  def good(ctx), do: Map.get(ctx, :outcomes, []) -- failing(ctx)

  @doc """
  The outcomes of a pipe's place that mean its step did not go well: the step type's own
  failures first (`rejected`), then `error`. None when the place has no step yet.
  """
  @spec failing(map()) :: [String.t()]
  def failing(ctx) do
    outcomes = Map.get(ctx, :outcomes, [])
    failures = Map.get(ctx, :failures, ["error"])

    case outcomes do
      [] -> []
      _some -> Enum.filter(outcomes, &(&1 in failures and &1 != "error")) ++ ["error"]
    end
  end

  @doc """
  The kind a stored pipe stands for when it names none (a draft written in code or a template):
  a cap is a `loop`, a condition a `condition`, an `on` among `failures` (or `error`) a
  `failure`, any other `on` a `success`, and nothing at all `always`.
  """
  @spec read_kind(map(), [String.t()]) :: String.t()
  def read_kind(%{"kind" => kind}, _failures) when is_binary(kind) and kind != "", do: kind
  def read_kind(%{"max_visits" => cap}, _failures) when is_integer(cap), do: "loop"

  def read_kind(%{"condition" => %{} = condition}, _failures) when condition != %{},
    do: "condition"

  def read_kind(%{"on" => on}, failures) when is_binary(on) and on != "" do
    case on in ["error" | failures] do
      true -> "failure"
      false -> "success"
    end
  end

  def read_kind(_pipe, _failures), do: "always"

  @doc "A badge's words cut to fit: at most 28 letters, the last an ellipsis when cut."
  @spec fit(String.t()) :: String.t()
  def fit(text) do
    case String.length(text) <= @badge do
      true -> text
      false -> String.slice(text, 0, @badge - 1) <> "…"
    end
  end

  @doc """
  The outcome a pipe takes: `params["on"]`, else the one it has, among `allowed`, else the first
  of `allowed`; a chosen outcome that is not allowed is the sentence that says so.
  """
  @spec pick(map(), map(), [String.t()]) :: {:ok, String.t()} | {:error, String.t()}
  def pick(_pipe, _params, []),
    do: {:error, gettext("The step before this pipe has no outcome for it to follow.")}

  def pick(_pipe, %{"on" => on}, allowed) when is_binary(on) and on != "" do
    case on in allowed do
      true ->
        {:ok, on}

      false ->
        {:error, gettext("Choose one of: %{outcomes}.", outcomes: Enum.join(allowed, ", "))}
    end
  end

  def pick(pipe, _params, [first | _rest] = allowed) do
    case pipe["on"] in allowed do
      true -> {:ok, pipe["on"]}
      false -> {:ok, first}
    end
  end
end

defmodule MishkaAutomation.PipeKinds.Always do
  @moduledoc "The core pipe kind `always` (the default): a run always takes it."
  use MishkaAutomation.PipeKind,
    key: "always",
    label: "Always",
    summary: "A run always takes it.",
    tone: "plain",
    icon: "chevr",
    make_words: "Make it always",
    made_words: "Made it always"

  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true
  @impl true
  def apply(_pipe, _params, _ctx), do: {:ok, %{}}
  @impl true
  def badge(_pipe, _ctx), do: nil
end

defmodule MishkaAutomation.PipeKinds.Condition do
  @moduledoc """
  The core pipe kind `condition`: a run takes it when its condition holds. It keeps the
  condition the pipe already had, or takes `params["condition"]` (a condition map, or `nil` to
  write it later); its badge is the condition's line.
  """
  use MishkaAutomation.PipeKind,
    key: "condition",
    label: "Condition",
    summary: "A run takes it when its condition holds.",
    tone: "ok",
    icon: "split",
    make_words: "Make it a condition",
    made_words: "Made it a condition"

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.PipeRule
  alias MishkaAutomation.PipeKind

  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true

  @impl true
  def apply(_pipe, %{"condition" => condition}, _ctx)
      when is_map(condition) or is_nil(condition),
      do: {:ok, %{condition: condition}}

  def apply(pipe, _params, _ctx), do: {:ok, %{condition: pipe["condition"]}}

  @impl true
  def badge(%{"condition" => %{} = condition}, _ctx) do
    case PipeRule.text(condition) do
      "" -> gettext("No condition yet")
      line -> PipeKind.fit(line)
    end
  end

  def badge(_pipe, _ctx), do: gettext("No condition yet")
end

defmodule MishkaAutomation.PipeKinds.Success do
  @moduledoc """
  The core pipe kind `success`: a run takes it when its group's last step ends with one of its
  good outcomes (any outcome that is not one of its step type's failures), the first one unless
  `params["on"]` names another.
  """
  use MishkaAutomation.PipeKind,
    key: "success",
    label: "Success path",
    summary: "A run takes it when the step before it went well.",
    tone: "ok",
    icon: "check",
    make_words: "Make it the success path",
    made_words: "Made it the success path"

  alias MishkaAutomation.PipeKind

  @impl true
  def outcomes(ctx), do: PipeKind.good(ctx)

  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true and PipeKind.good(ctx) != []

  @impl true
  def apply(pipe, params, ctx) do
    with {:ok, on} <- PipeKind.pick(pipe, params, PipeKind.good(ctx)), do: {:ok, %{on: on}}
  end

  @impl true
  def badge(pipe, ctx), do: PipeKind.words(pipe["on"], Map.get(ctx, :labels, %{}))
end

defmodule MishkaAutomation.PipeKinds.Failure do
  @moduledoc """
  The core pipe kind `failure`: a run takes it when its group's last step fails (`error`) or ends
  with one of its step type's failures (`rejected`, `timed_out`); the step type's own first one
  unless `params["on"]` names another, else `error`.
  """
  use MishkaAutomation.PipeKind,
    key: "failure",
    label: "Failure path",
    summary: "A run takes it when the step before it did not go well.",
    tone: "no",
    icon: "x",
    make_words: "Make it the failure path",
    made_words: "Made it the failure path"

  alias MishkaAutomation.PipeKind

  @impl true
  def outcomes(ctx), do: PipeKind.failing(ctx)

  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true and Map.get(ctx, :outcomes, []) != []

  @impl true
  def apply(pipe, params, ctx) do
    with {:ok, on} <- PipeKind.pick(pipe, params, PipeKind.failing(ctx)), do: {:ok, %{on: on}}
  end

  @impl true
  def badge(pipe, ctx), do: PipeKind.words(pipe["on"] || "error", Map.get(ctx, :labels, %{}))
end

defmodule MishkaAutomation.PipeKinds.Loop do
  @moduledoc """
  The core pipe kind `loop`: a pipe back to a group a run already passed, taken at most
  `max_visits` times (`params["max_visits"]`, else the pipe's, else the app's default); when its
  rounds are used up the run takes the next pipe or fails (`at_cap`, `pipe` or `fail`).
  """
  use MishkaAutomation.PipeKind,
    key: "loop",
    label: "Loop",
    summary: "A run goes back, at most a few rounds.",
    tone: "loop",
    icon: "loop",
    make_words: "Make it a loop",
    made_words: "Made it a loop",
    back?: true

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Defaults

  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] == true

  @impl true
  def apply(pipe, params, _ctx) do
    cap = first([rounds(params["max_visits"]), pipe["max_visits"], Defaults.get().loops.default])
    at_cap = first([params["at_cap"], pipe["at_cap"], "pipe"])

    with :ok <- capped(cap, Defaults.loop_ceiling()), :ok <- after_cap(at_cap) do
      {:ok, %{max_visits: cap, at_cap: at_cap}}
    end
  end

  defp first(values), do: Enum.find(values, &(not is_nil(&1)))

  defp capped(cap, ceiling) when is_integer(cap) and cap >= 1 and cap <= ceiling, do: :ok

  defp capped(_cap, ceiling),
    do: {:error, gettext("A loop goes round from 1 to %{max} times.", max: ceiling)}

  defp after_cap(at_cap) when at_cap in ["pipe", "fail"], do: :ok

  defp after_cap(_at_cap),
    do: {:error, gettext("When the rounds are used up, take the next pipe or fail the run.")}

  @impl true
  def badge(%{"max_visits" => cap}, _ctx) when is_integer(cap),
    do: gettext("Go back, max %{cap}", cap: cap)

  def badge(_pipe, _ctx), do: gettext("Go back")

  defp rounds(cap) when is_integer(cap), do: cap

  defp rounds(cap) when is_binary(cap) do
    case Integer.parse(String.trim(cap)) do
      {number, ""} -> number
      _not_a_number -> if String.trim(cap) == "", do: nil, else: :wrong
    end
  end

  defp rounds(_none), do: nil
end
