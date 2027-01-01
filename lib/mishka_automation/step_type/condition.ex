# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Condition do
  @moduledoc """
  Chooses a path: `true` when its rules hold (all of them, or any one), `false` otherwise.

  A rule reads one value of the run by its path, the way the Builder offers it: `input.title`, or
  `steps.fetch.output.status`, or `steps.fetch.output.items.0.sku` for a list item, or
  `trigger.start` (the key of the start its run began at) and `trigger.type`. It compares
  the value with `Jido.Expr`, so the operators are a fixed, data-only set and nothing is evaluated.
  A rule's value comes from a form as text, so it takes the type of the value it is compared with
  (`"200"` against a status of `200`). Ordering across types (a number against text) would follow
  Erlang's term order in `Jido.Expr`, which a person would not expect, so such a comparison is
  false. To be equal to nothing (an empty value) is to be empty: a field nobody filled may be nil or
  an empty text, and a rule that told them apart would find none of them.
  """

  use MishkaAutomation.StepType,
    key: "condition",
    label: "Choose a path",
    summary: "Goes one way when its rules hold, and the other way when not.",
    kind: :branch,
    effect: :none,
    repeat: :harmless,
    memory: true,
    outcomes: ["true", "false"],
    settings: MishkaAutomation.StepType.Condition.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Logger

  alias MishkaAutomation.Hub.Error.Raised

  alias MishkaAutomation.ScriptLanguages

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "if, else, when, branch, switch, compare, rule"

  defmodule Settings do
    @moduledoc "The rules of a condition step, at least one, or the expression of a loop's pipe in its language."
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :match, String.t(),
        default: "all",
        derives: "sanitize(trim, downcase) validate(enum=String[all::any])"

      sub_field :rules, list(struct()), structs: true, authorized_fields: true do
        field :path, String.t(),
          enforce: true,
          derives:
            "sanitize(trim) validate(string, max_len=200, regex=^[a-z0-9_]+(\\.[a-z0-9_]+)*$)"

        field :op, String.t(),
          enforce: true,
          derives:
            "sanitize(trim, downcase) validate(enum=String[eq::neq::gt::gte::lt::lte::contains::one_of::empty::not_empty])"

        field :value, any()
      end

      field :script, String.t(),
        derives: "validate(optional=[string, max_len=2000])",
        doc:
          "An expression that holds when it answers true, in place of the rules, in `language`."

      field :language, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=80])",
        doc:
          "The key of the script language `script` is written in (`MishkaAutomation.ScriptLanguages`); none is Lua."
    end

    @doc false
    def check(%{rules: [_ | _]} = attrs), do: {:ok, attrs}
    def check(%{script: script} = attrs) when is_binary(script), do: {:ok, attrs}

    def check(_attrs),
      do: {:error, %{field: :rules, action: :rules, message: gettext("Add at least one rule.")}}
  end

  @doc """
  The operators a rule compares with, `{words, op}` in the order a form offers them: the one list
  of a Choose a path rule (`MishkaAutomation.Builder.ConditionSetup`) and of a pipe's condition
  (`MishkaAutomation.Builder.AddPipe`, `MishkaAutomation.Builder.PipeRule`), which compiles to a
  rule (`MishkaAutomation.Workflow.Draft`). The words are msgids of the `mishka_gervaz` domain,
  which a gervaz form translates as it draws them.
  """
  @spec operators() :: [{String.t(), String.t()}]
  def operators do
    [
      {dgettext_noop("mishka_gervaz", "is equal to"), "eq"},
      {dgettext_noop("mishka_gervaz", "is not equal to"), "neq"},
      {dgettext_noop("mishka_gervaz", "is more than"), "gt"},
      {dgettext_noop("mishka_gervaz", "is at least"), "gte"},
      {dgettext_noop("mishka_gervaz", "is less than"), "lt"},
      {dgettext_noop("mishka_gervaz", "is at most"), "lte"},
      {dgettext_noop("mishka_gervaz", "contains"), "contains"},
      {dgettext_noop("mishka_gervaz", "is one of (a, b, c)"), "one_of"},
      {dgettext_noop("mishka_gervaz", "is empty"), "empty"},
      {dgettext_noop("mishka_gervaz", "is not empty"), "not_empty"}
    ]
  end

  @doc "Whether a rule with the operator `op` compares with a value: all but empty and not empty."
  @spec valued?(String.t() | nil) :: boolean()
  def valued?(op), do: op not in ["empty", "not_empty"]

  @doc "Its Setup in the Builder is a rules editor (`MishkaAutomation.Builder.ConditionSetup`)."
  @impl MishkaAutomation.StepType
  def setup_form, do: MishkaAutomation.Builder.ConditionSetup

  defmodule Output do
    @moduledoc "What a condition hands on: whether its rules held."
    use GuardedStruct

    guardedstruct do
      field :holds, boolean(), derives: "validate(boolean)", doc: "Whether its rules held."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "Whether its rules held."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "The path of each rule."
  def reads(%{"rules" => [_one | _more] = rules}), do: for(%{"path" => path} <- rules, do: path)
  def reads(_an_expression), do: []

  @impl MishkaAutomation.StepType
  @doc "Whether its rules hold is a yes or a no."
  def typed(_settings), do: %{"holds" => %{"yes_no" => true}}

  @impl Jido.Action
  def run(%{settings: %{script: script}} = params, context) when is_binary(script) do
    data = Map.get(params, :input) || %{}

    globals = [
      round: max((context[:visit] || 1) - 1, 0),
      input: data["input"],
      steps: data["steps"],
      trigger: data["trigger"],
      run: data["run"],
      item: data["item"],
      index: data["index"]
    ]

    language = params.settings.language

    case ran(language, script, globals, context[:site_id]) do
      {:ok, holds} ->
        {:ok, %{outcome: to_string(holds), output: %{"holds" => holds}}}

      {:error, reason} ->
        {:error, %{message: failed(reason, script, language), retryable: false}}
    end
  end

  def run(%{settings: settings} = params, _context) do
    data = Map.get(params, :input) || %{}
    results = Enum.map(settings.rules || [], &holds?(&1, data))

    holds =
      case settings.match do
        "any" -> Enum.any?(results)
        _all -> Enum.all?(results)
      end

    {:ok, %{outcome: to_string(holds), output: %{"holds" => holds}}}
  end

  # A language a master turned off for the site stops a published workflow too, not only its save.
  defp ran(language, script, globals, site_id) do
    case ScriptLanguages.fetch(language) do
      {:ok, module} ->
        if ScriptLanguages.on?(module, site_id),
          do: ScriptLanguages.expression(language, script, globals),
          else: {:error, :off}

      :error ->
        {:error, :unknown_language}
    end
  end

  defp failed(:off, _script, language),
    do:
      plain("default", gettext_noop("{$language} is not on for this site: a master turns it on."),
        language: ScriptLanguages.label(language)
      )

  defp failed(:empty, _script, language),
    do:
      plain("default", gettext_noop("The {$language} expression is empty."),
        language: ScriptLanguages.label(language)
      )

  defp failed(:too_long, _script, language) do
    case ScriptLanguages.key(language) == ScriptLanguages.default() do
      true ->
        plain(
          "default",
          gettext_noop(
            "A Lua expression is at most {$count} characters, with no Lua comment (--)."
          ),
          count: ScriptLanguages.longest(language)
        )

      false ->
        plain("default", gettext_noop("A {$language} expression is at most {$count} characters."),
          language: ScriptLanguages.label(language),
          count: ScriptLanguages.longest(language)
        )
    end
  end

  defp failed(:unreadable, _script, language),
    do:
      plain(
        "default",
        gettext_noop("The {$language} expression is not one {$language} expression."),
        language: ScriptLanguages.label(language)
      )

  defp failed(:unknown_language, _script, language),
    do:
      plain("default", gettext_noop("No script language {$language} is installed."),
        language: language
      )

  defp failed(:no_expression, _script, language),
    do:
      plain("default", gettext_noop("{$language} runs no expression."),
        language: ScriptLanguages.label(language)
      )

  defp failed(%{message: message} = failure, _script, _language)
       when is_binary(message) and not is_exception(failure),
       do: message

  defp failed(exception, script, language) do
    Logger.warning("An expression failed: " <> Raised.kinds(exception))
    words = ScriptLanguages.label(language)

    case ScriptLanguages.refused_calls(language, script) do
      {:ok, [%{call: call} | _rest]} ->
        plain(
          "default",
          gettext_noop("The {$language} expression calls {$call}, which it may not call."),
          language: words,
          call: call
        )

      _none ->
        plain("default", gettext_noop("The {$language} expression could not run."),
          language: words
        )
    end
  end

  @doc """
  Reads one value of `data` by its dotted path; a part that is a number reads a list item.
  A key is never made an atom.
  """
  @spec read(map() | list(), String.t()) :: term()
  def read(data, path) do
    path
    |> String.split(".")
    |> Enum.reduce_while(data, fn part, current ->
      case step(current, part) do
        {:ok, value} -> {:cont, value}
        :error -> {:halt, nil}
      end
    end)
  end

  defp step(map, part) when is_map(map), do: Map.fetch(map, part)

  defp step(list, part) when is_list(list) do
    case Integer.parse(part) do
      {index, ""} when index >= 0 -> Enum.fetch(list, index)
      _ -> :error
    end
  end

  defp step(_value, _part), do: :error

  defp holds?(%{path: path, op: op, value: value}, data),
    do: data |> read(path) |> holds?(op, value)

  @doc """
  Whether `left` compares with `value` by the operator `op` of `operators/0`, as a rule of this step
  does: a value a form gives as text takes the type of `left`.

      iex> MishkaAutomation.StepType.Condition.holds?(200, "eq", "200")
      true
      iex> MishkaAutomation.StepType.Condition.holds?("Billing", "one_of", "Sales, Billing")
      true
      iex> MishkaAutomation.StepType.Condition.holds?(nil, "eq", "")
      true
  """
  @spec holds?(term(), String.t(), term()) :: boolean()
  def holds?(left, "eq", nothing) when nothing in [nil, ""], do: empty?(left)
  def holds?(left, "neq", nothing) when nothing in [nil, ""], do: not empty?(left)
  def holds?(left, op, value), do: compare(op, left, like(left, value))

  defp compare("empty", left, _right), do: empty?(left)
  defp compare("not_empty", left, _right), do: not empty?(left)

  defp compare("contains", left, right) when is_binary(left) and is_binary(right),
    do: String.contains?(left, right)

  defp compare("contains", left, right) when is_list(left), do: expr(:in, [right, left])
  defp compare("contains", _left, _right), do: false
  defp compare("one_of", left, right) when is_list(right), do: expr(:in, [left, right])

  defp compare("one_of", left, right) when is_binary(right),
    do: expr(:in, [to_text(left), right |> String.split(",") |> Enum.map(&String.trim/1)])

  defp compare("one_of", _left, _right), do: false
  defp compare(op, left, right), do: expr(operator(op), [left, right])

  defp operator("eq"), do: :==
  defp operator("neq"), do: :!=
  defp operator("gt"), do: :>
  defp operator("gte"), do: :>=
  defp operator("lt"), do: :<
  defp operator("lte"), do: :<=

  defp expr(op, [left, right])
       when op in [:>, :>=, :<, :<=] and not (is_number(left) and is_number(right)) and
              not (is_binary(left) and is_binary(right)),
       do: false

  defp expr(op, operands) do
    with {:ok, expression} <- Jido.Expr.new(op, operands),
         {:ok, true} <- Jido.Expr.evaluate(expression) do
      true
    else
      _other -> false
    end
  end

  defp like(left, value) when is_number(left) and is_binary(value),
    do: number_like(left, Float.parse(String.trim(value)), value)

  defp like(left, "true") when is_boolean(left), do: true
  defp like(left, "false") when is_boolean(left), do: false
  defp like(_left, value), do: value

  defp number_like(left, {number, ""}, _value) when is_integer(left) and number == trunc(number),
    do: trunc(number)

  defp number_like(_left, {number, ""}, _value), do: number
  defp number_like(_left, _parsed, value), do: value

  defp to_text(value) when is_binary(value), do: value
  defp to_text(value) when is_number(value) or is_boolean(value), do: to_string(value)
  defp to_text(_value), do: nil

  defp empty?(nil), do: true
  defp empty?(""), do: true
  defp empty?([]), do: true
  defp empty?(map) when map == %{}, do: true
  defp empty?(_value), do: false
end
