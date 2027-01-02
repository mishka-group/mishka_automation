# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeKind do
  @moduledoc """
  What a pipe of the Builder is: always taken, taken when a condition holds, the success or the
  failure path of its group's last step, a loop back, or the way one trigger's line joins
  another's. The pipe stores its kind's key
  (`MishkaAutomation.Workflow.Draft.Pipe` `kind`); its tone is the colour it is drawn in by
  default, which a person may change (`MishkaAutomation.PipeColour`, ADR 0081), so a rule that
  asks what a pipe means reads its kind, never its colour. Every
  kind compiles to the `on`, `condition` (or a Lua `script`), `max_visits` and `at_cap` the
  engine already runs, so the engine never sees a kind.

  The core's are `always`, `condition`, `success`, `failure`, `loop`, `script_loop`, `meet`
  and `split`; an extension adds its own on `"automation:pipe_kinds"` (`MishkaAutomation.Plugins`), such as
  "Otherwise" or "On timeout", with one hook and one module:

      defmodule MyExtension.PipeKind.Otherwise do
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
  pipe that goes back as the loop is (`back?`) or for one that joins another trigger's line as the
  meet is (`meets?`), be a kind whose pipes out of one group a run takes all at once (`splits?`), and
  offer the Pipe tab's outcome select (`outcomes/1`); `make_words/1`, `made_words/1`, `back?/1`,
  `meets?/1`, `splits?/1`, `outcomes/2` and `outcomes?/1` read them with the builder's defaults for a
  kind that leaves them out. The right-press menu, the Pipe tab's kinds
  and outcomes, the canvas, the draft's checks and the Audit's loop fix read these, never a core
  kind's key.

  Its tone is its pipe's default colour. One of the workflow's four (`plain`, `ok`, `no`, `loop`)
  takes the workflow's colours, and a kind of tone `no` also marks a failure path (a group may
  still go on beside it). A colour of the palette (`blue`, `purple`, `teal`, `pink`,
  `MishkaAutomation.PipeColour`) needs nothing more. Any other name is the kind's own tone, drawn
  in its `colours` (one CSS colour for
  the line, the ports and the badge, or `line` with the badge's `fill`, `border` and `ink`), which
  the workflow kind hands the canvas each time it draws (`edge_colours/0`). A builder colour token
  (`var(--pb-…)`) follows dark mode; a plain colour stays as it is:

      use MishkaAutomation.PipeKind,
        key: "my_extension.on_timeout",
        label: "On timeout",
        summary: "Taken when the step before it timed out.",
        tone: "timeout",
        colours: %{line: "#0e7490", fill: "#ecfeff", ink: "#155e75"},
        icon: "clock"

  `ctx` is what the Builder knows about the pipe where it stands:

    * `:back?`: the pipe goes back to a group a run already passed (a loop's place).
    * `:meets?`: the pipe goes from one trigger's line into another's (a meet's place).
    * `:target`: the name of the group the pipe enters, for a badge that names it ("Joins Check the request").
    * `:outcomes`: the outcomes of its group's last step, `"error"` among them.
    * `:failures`: those of them that mean it did not go well (`MishkaAutomation.StepType.failures/1`).
    * `:labels`: the words of each outcome, by its name, for a badge ("If approved").
    * `:step_ids`: the ids of the draft's steps, for a kind that reads a condition.
    * `:document`, `:site_id` and `:actor`, for a plugin kind that reads more.

  The core kinds and what they share:

  | Kind | Writes | Tone | Badge with no name |
  |---|---|---|---|
  | `always` | nothing | `plain` | none |
  | `condition` | `condition` | `blue`, its own | the condition's line, at most 28 letters |
  | `success` | `on`, a good outcome (the first by default) | `ok` | "If approved", "If it works" |
  | `failure` | `on`, a failing outcome or all of them (`any_failure`, the first choice where the step type has failures of its own; else `error`) | `no` | "If it does not go well", "If rejected", "If it fails" |
  | `loop` | `max_visits` (the runs of its group, the first counted), `at_cap`, `keep_rounds` | `loop` | "At most 3 runs" |
  | `script_loop` | `script`, `max_visits`, `at_cap`, `keep_rounds` | `loop` | "At most 3 runs" |
  | `meet` | nothing | `plain` | "Joins <the group it enters>", else "Joins another line" |
  | `split` | nothing | `teal`, its own | "At the same time" |

  Every kind's pipe is one the engine already runs: `on`, `condition` and `max_visits` are what
  `MishkaAutomation.Workflow.Draft` compiles. The words of an outcome on a badge are `words/2`,
  the good and the failing outcomes of a pipe's place `good/1` and `failing/1`, and the kind a
  stored pipe without one is read as `read_kind/2`.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins

  @typedoc "What the Builder knows about a pipe where it stands; see the moduledoc."
  @type ctx :: %{
          optional(:back?) => boolean(),
          optional(:meets?) => boolean(),
          optional(:target) => String.t() | nil,
          optional(:outcomes) => [String.t()],
          optional(:failures) => [String.t()],
          optional(:labels) => %{String.t() => String.t()},
          optional(:step_ids) => [String.t()],
          optional(:document) => map(),
          optional(:paths) => term(),
          optional(:site_id) => String.t() | nil,
          optional(:actor) => map() | nil
        }

  @typedoc "The pipe's fields a kind writes; a key left out is cleared."
  @type fields :: %{
          optional(:on) => String.t() | nil,
          optional(:condition) => map() | nil,
          optional(:script) => String.t() | nil,
          optional(:language) => String.t() | nil,
          optional(:max_visits) => pos_integer() | nil,
          optional(:at_cap) => String.t() | nil,
          optional(:keep_rounds) => boolean() | nil
        }

  guardedstruct main_validator: {__MODULE__, :check} do
    field :tone, String.t(),
      enforce: true,
      derives: "validate(string, max_len=40, regex=^[a-z][a-z0-9_]*$)",
      doc: """
      Its default colour: one of the workflow's `plain`, `ok`, `no` and `loop`, a palette colour
      (`blue`, `purple`, `teal`, `pink`), or a name of its own drawn in its `colours`.
      """

    sub_field :colours, struct(),
      doc: """
      The colours of a tone of its own: `line` (its line, ports and badge), and the badge's `fill`,
      `border` and `ink` when it is tinted. Only for a tone that is not one of the workflow's.
      """ do
      field :line, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=120)"
      field :fill, String.t(), derives: "validate(string, not_empty, max_len=120)"
      field :border, String.t(), derives: "validate(string, not_empty, max_len=120)"
      field :ink, String.t(), derives: "validate(string, not_empty, max_len=120)"
    end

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

    field :meets?, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: """
      Whether it is a kind for a pipe that joins one trigger's line into another's, as the meet
      is: such a kind is the only one offered for a pipe across lines, never for one inside a
      line, the right-press menu leaves it out (a pipe across lines is drawn), and the draft
      counts no group it enters in the line it leaves (`MishkaAutomation.Workflow.Draft.lines/1`).
      """

    field :splits?, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: """
      Whether a run takes every pipe of this kind out of one group at the same time, as the split is:
      each such pipe is one way, and the ways wait for each other where they lead to the same group
      (`MishkaAutomation.Workflow.Splits`).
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
  @tones ~w(plain ok no loop)
  @any_failure "any_failure"
  @palette ~w(blue purple teal pink)

  @doc false
  @spec check(map()) :: {:ok, map()} | {:error, map()}
  def check(attrs) do
    case {Map.get(attrs, :tone), Map.get(attrs, :colours)} do
      {tone, nil} when tone not in @tones and tone not in @palette ->
        {:error,
         %{field: :colours, action: :colours, message: "A tone of its own needs its colours."}}

      {tone, %{}} when tone in @tones or tone in @palette ->
        {:error,
         %{
           field: :colours,
           action: :colours,
           message:
             "A workflow tone (plain, ok, no, loop) or a palette colour keeps its own colours."
         }}

      _fits ->
        {:ok, attrs}
    end
  end

  @doc """
  The tones of the installed kinds that are their own (not one of the workflow's four), each with
  its colours as the builder takes them (`MishkaCmsCore.Builder.Kind.Document` `edge_colours/0`);
  the first of two kinds with one tone wins.
  """
  @spec edge_colours() :: [{String.t(), keyword()}]
  def edge_colours do
    for kind <- Plugins.all(:pipe_kinds),
        %{tone: tone, colours: %{} = colours} <- [Plugins.values(kind)],
        do:
          {tone,
           colours |> Map.take([:line, :fill, :border, :ink]) |> Enum.reject(&is_nil(elem(&1, 1)))}
  end

  @doc ~s[`kind`'s `make_words`, else "Make it: <its label>".]
  @spec make_words(module()) :: String.t()
  def make_words(kind) do
    case kind.info() do
      %{make_words: nil, label: label} -> gettext("Make it: {$kind}", kind: label)
      %{make_words: words} -> words
    end
  end

  @doc ~s[`kind`'s `made_words`, else "Made it: <its label>".]
  @spec made_words(module()) :: String.t()
  def made_words(kind) do
    case kind.info() do
      %{made_words: nil, label: label} -> gettext("Made it: {$kind}", kind: label)
      %{made_words: words} -> words
    end
  end

  @doc "Whether `kind` is a kind for a pipe that goes back."
  @spec back?(module()) :: boolean()
  def back?(kind), do: kind.info().back?

  @doc "Whether `kind` is a kind for a pipe that joins another trigger's line."
  @spec meets?(module()) :: boolean()
  def meets?(kind), do: kind.info().meets?

  @doc "Whether a run takes every pipe of `kind` out of one group at the same time."
  @spec splits?(module()) :: boolean()
  def splits?(kind), do: kind.info().splits?

  @doc "`kind`'s `outcomes/1` for `ctx`, else none."
  @spec outcomes(module(), ctx()) :: [String.t()]
  def outcomes(kind, ctx) do
    case outcomes?(kind) do
      true -> kind.outcomes(ctx)
      false -> []
    end
  end

  @doc """
  Whether `kind` follows an outcome of its group's last step (it answers `outcomes/1`, as the
  success and failure paths do), so its pipe names one in `on`.
  """
  @spec outcomes?(module()) :: boolean()
  def outcomes?(kind), do: Code.ensure_loaded?(kind) and function_exported?(kind, :outcomes, 1)

  @doc """
  What a failure path keeps in `on` to follow every way its group's last step may not go well:
  each failing outcome that no other pipe of the group names (`MishkaAutomation.Workflow.Draft`).
  """
  @spec any_failure() :: String.t()
  def any_failure, do: @any_failure

  @doc """
  The words of an outcome on a pipe's badge: "If approved", "If it fails" for `error`, "If it
  works" for `ok`; an outcome named nowhere reads from its name ("If out of stock"). `labels`
  (the `:labels` of a kind's ctx) wins when it names the outcome.
  """
  @spec words(String.t() | nil, map()) :: String.t()
  def words(outcome, labels \\ %{})

  def words(outcome, labels) when is_map_key(labels, outcome), do: Map.fetch!(labels, outcome)
  def words("error", _labels), do: gettext("If it fails")
  def words(@any_failure, _labels), do: gettext("If it does not go well")
  def words("ok", _labels), do: gettext("If it works")
  def words("approved", _labels), do: gettext("If approved")
  def words("rejected", _labels), do: gettext("If rejected")
  def words("changes", _labels), do: gettext("If changes are asked")
  def words("answered", _labels), do: gettext("If answered")
  def words("timed_out", _labels), do: gettext("If it times out")
  def words("healthy", _labels), do: gettext("If healthy")
  def words("unhealthy", _labels), do: gettext("If unhealthy")
  def words("no_tools", _labels), do: gettext("If it has no tools")
  def words("no_answer", _labels), do: gettext("If the notes do not answer")
  def words("true", _labels), do: gettext("If true")
  def words("false", _labels), do: gettext("If false")
  def words(nil, _labels), do: gettext("If it works")

  def words(outcome, _labels),
    do: gettext("If {$outcome}", outcome: name(outcome))

  @doc "An outcome as a sentence names it, never by its code: \"no tools\" for `no_tools`."
  @spec name(String.t()) :: String.t()
  def name(outcome) when is_binary(outcome), do: String.replace(outcome, "_", " ")

  @doc """
  What a step did when it ended on `outcome`, as part of a sentence: "it stops at its cap" for
  `capped`. One named nowhere, such as a classification's own label, is told by its name:
  `it ends with "out of stock"`.
  """
  @spec ending(String.t()) :: String.t()
  def ending("error"), do: gettext("it fails")
  def ending("failed"), do: gettext("it fails")
  def ending("late"), do: gettext("it is late")
  def ending("stopped"), do: gettext("a person stops it")
  def ending("refused"), do: gettext("it is refused")
  def ending("capped"), do: gettext("it stops at its cap")
  def ending("no_tools"), do: gettext("it may use none of its tools")
  def ending("no_answer"), do: gettext("the notes do not answer it")
  def ending("invalid"), do: gettext("its answer does not fit")
  def ending("unknown"), do: gettext("it cannot tell")
  def ending("unsure"), do: gettext("it is not sure")
  def ending("nothing"), do: gettext("it finds nothing")
  def ending("rejected"), do: gettext("it is rejected")
  def ending("timed_out"), do: gettext("it times out")
  def ending("unhealthy"), do: gettext("it is unhealthy")

  def ending(outcome),
    do: gettext("it ends with \"{$outcome}\"", outcome: name(outcome))

  @doc "`ending/1` of each of `outcomes`, as one list: \"it is refused, it stops at its cap or a person stops it\"."
  @spec endings([String.t()]) :: String.t()
  def endings([one]), do: ending(one)

  def endings(outcomes) do
    {first, [last]} = Enum.split(outcomes, -1)

    gettext("{$first} or {$last}",
      first: Enum.map_join(first, ", ", &ending/1),
      last: ending(last)
    )
  end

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
  a Lua expression is a `script_loop`, a cap a `loop`, a condition a `condition`, an `on` among
  `failures` (or `error`, or `any_failure/0`) a `failure`, any other `on` a `success`, and nothing at all `always`.
  """
  @spec read_kind(map(), [String.t()]) :: String.t()
  def read_kind(%{"kind" => kind}, _failures) when is_binary(kind) and kind != "", do: kind
  def read_kind(%{"script" => script}, _failures) when is_binary(script), do: "script_loop"
  def read_kind(%{"max_visits" => cap}, _failures) when is_integer(cap), do: "loop"

  def read_kind(%{"condition" => %{} = condition}, _failures) when condition != %{},
    do: "condition"

  def read_kind(%{"on" => on}, failures) when is_binary(on) and on != "" do
    case on in ["error", @any_failure | failures] do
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
        {:error, gettext("Choose one of: {$outcomes}.", outcomes: Enum.join(allowed, ", "))}
    end
  end

  def pick(pipe, _params, [first | _rest] = allowed) do
    case pipe["on"] in allowed do
      true -> {:ok, pipe["on"]}
      false -> {:ok, first}
    end
  end
end
