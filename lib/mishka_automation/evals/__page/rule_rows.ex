# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.RuleRows do
  @moduledoc """
  The rules of an example as the rows a person fills (`MishkaAutomation.Evals.Page.WorkflowCaseForm`,
  #330): what a row looks at, how it compares and what with, a list of texts one a line, and whether
  the example may still pass without it (`"soft"`).

    * `kinds/0`: how a row compares, in words;
    * `looks/2`: what a row may look at, the values the steps of a draft hand on;
    * `rows/1` and `expect/1`: an example's `expect` as rows, and back.

  A length with a least and a most reads as two rows, which hold the same together. A check no row
  can say, one of a plugin, is no row; the form keeps it as it is (`others/1`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Engine.Trial
  alias MishkaAutomation.{PlainWords, Plugins}
  alias MishkaAutomation.StepType.{Condition, Output}

  @lengths %{
    "words_least" => {"words", "least"},
    "words_most" => {"words", "most"},
    "letters_least" => {"letters", "least"},
    "letters_most" => {"letters", "most"}
  }
  @lists %{"holds" => "rule.holds", "holds_none" => "rule.holds_none", "one_of" => "rule.one_of"}
  @tools %{"uses" => true, "uses_not" => false}
  @steps ["shape", "acts", "acts_not" | Map.keys(@tools)]
  @ours ~w(rule.value rule.holds rule.holds_none rule.one_of rule.length rule.shape rule.called rule.used)

  @doc "How a row compares: `{words, key}`, the everyday ones first."
  @spec kinds() :: [{String.t(), String.t()}]
  def kinds do
    [
      {dgettext_noop("mishka_gervaz", "holds every one of these texts"), "holds"},
      {dgettext_noop("mishka_gervaz", "holds none of these texts"), "holds_none"},
      {dgettext_noop("mishka_gervaz", "is one of these"), "one_of"}
      | Enum.reject(Condition.operators(), fn {_words, op} -> op in ["one_of", "contains"] end)
    ] ++
      [
        {dgettext_noop("mishka_gervaz", "has at least this many words"), "words_least"},
        {dgettext_noop("mishka_gervaz", "has at most this many words"), "words_most"},
        {dgettext_noop("mishka_gervaz", "has at least this many letters"), "letters_least"},
        {dgettext_noop("mishka_gervaz", "has at most this many letters"), "letters_most"},
        {dgettext_noop("mishka_gervaz", "has every field the step names"), "shape"},
        {dgettext_noop("mishka_gervaz", "would run"), "acts"},
        {dgettext_noop("mishka_gervaz", "would not run"), "acts_not"},
        {dgettext_noop("mishka_gervaz", "asks for this tool"), "uses"},
        {dgettext_noop("mishka_gervaz", "does not ask for this tool"), "uses_not"}
      ]
  end

  @doc """
  The name of a check a row can say, in the words the row is picked by, so a check is called the
  same wherever it is read; nil for one no single row says.
  """
  @spec name(map()) :: String.t() | nil
  def name(%{"check" => key} = check) when key in @ours do
    with [{rule, _shown}] <- said(key, check["options"] || %{}),
         {words, _rule} <- List.keyfind(kinds(), rule, 1) do
      {first, rest} = String.split_at(words, 1)
      String.upcase(first) <> rest
    else
      _none_or_two -> nil
    end
  end

  def name(_check), do: nil

  @doc """
  What a row may look at in a workflow of `steps` (a draft's) on `site_id`, `{words, path}`: each value a
  step with a model hands on, each value a step that acts would use, and the step itself, for a rule
  about the step. One query for a tool of an outside server.
  """
  @spec looks([map()], String.t()) :: [{String.t(), String.t()}]
  def looks(steps, site_id) do
    for %{"id" => _id, "type" => type} = step <- steps || [],
        {:ok, module} <- [Plugins.fetch(:step_types, type)],
        look <- looks_of(module, Plugins.values(module), step, site_id),
        do: look
  end

  defp looks_of(module, %{kind: kind}, %{"id" => id} = step, _site) when kind in [:ai, :agent] do
    name = step["name"] || id
    type = Output.entries(module)
    entries = Output.entries(module, step["settings"]) || type
    known = MapSet.new(type, & &1.name)

    [
      {name, "steps.#{id}"}
      | for(
          %{name: key} <- entries,
          do: {"#{name} · #{value_words(key, known)}", "steps.#{id}.output.#{key}"}
        )
    ]
  end

  defp looks_of(_module, %{effect: :none}, _step, _site_id), do: []

  defp looks_of(_module, _info, %{"id" => id} = step, site_id) do
    name = step["name"] || id
    if Trial.reads?(step, site_id), do: [], else: [{name, "steps.#{id}"} | would(step, name)]
  end

  # A value the step type brings is said in words; one the workflow's author named stays as written.
  defp value_words(key, known), do: if(key in known, do: PlainWords.value(key), else: key)

  defp would(%{"id" => id, "settings" => %{"args" => %{} = args}}, name) do
    for {arg, _value} <- Enum.sort(args) do
      {gettext("{$step} · would use {$value}", step: name, value: arg),
       "steps.#{id}.would.args.#{arg}"}
    end
  end

  defp would(_step, _name), do: []

  @doc "The keys of the checks a row can say."
  @spec ours() :: [String.t()]
  def ours, do: @ours

  @doc "The rows of an example's `expect`, the checks a row can say."
  @spec rows([map()]) :: [map()]
  def rows(expect), do: Enum.flat_map(expect || [], &row/1)

  @doc "The checks of `expect` no row says: a plugin's, or a judge's."
  @spec others([map()]) :: [map()]
  def others(expect), do: Enum.reject(expect || [], &(&1["check"] in @ours))

  defp row(%{"check" => check, "options" => options} = expected) do
    base = %{"path" => options["path"], "soft" => expected["must"] == false}

    for {rule, more} <- said(check, options),
        do: base |> Map.merge(more) |> Map.put("rule", rule)
  end

  defp said("rule.value", %{"op" => op} = options) when op in ["one_of", "contains"],
    do: [
      {if(op == "one_of", do: "one_of", else: "holds"),
       %{"value" => lines(split(options["value"], op))}}
    ]

  defp said("rule.value", %{"op" => op} = options),
    do: [{op, %{"value" => text(options["value"])}}]

  defp said("rule.shape", options),
    do: [{"shape", %{"path" => options["step"] && "steps.#{options["step"]}"}}]

  defp said("rule.called", %{"step" => step} = options),
    do: [
      {if(options["called"] == false, do: "acts_not", else: "acts"), %{"path" => "steps.#{step}"}}
    ]

  defp said("rule.used", options) do
    for {rule, used?} <- @tools,
        used? == (options["used"] != false),
        do:
          {rule,
           %{"path" => options["step"] && "steps.#{options["step"]}", "value" => options["tool"]}}
  end

  # A length with no number yet is still a row, of the bound it names.
  defp said("rule.length", options) do
    named = for bound <- ["least", "most"], options[bound], do: bound

    for {rule, {unit, bound}} <- Enum.sort(@lengths),
        unit == (options["unit"] || "letters"),
        if(named == [], do: is_map_key(options, bound), else: bound in named),
        do: {rule, %{"value" => text(options[bound])}}
  end

  defp said(check, options) do
    for {rule, ^check} <- @lists, do: {rule, %{"value" => lines(options["texts"])}}
  end

  defp split(value, "one_of") when is_binary(value),
    do: value |> String.split(",") |> Enum.map(&String.trim/1)

  defp split(value, _op), do: List.wrap(value)

  defp lines(texts), do: texts |> List.wrap() |> Enum.map_join("\n", &text/1)

  defp text(nil), do: nil
  defp text(value) when is_binary(value), do: value
  defp text(value), do: JSON.encode!(value)

  @doc "The `expect` of filled `rows`, or what is wrong with the first row that cannot be kept."
  @spec expect([map()]) :: {:ok, [map()]} | {:error, String.t()}
  def expect(rows) do
    rows
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {row, number}, {:ok, kept} ->
      case expected(row) do
        {:ok, expected} -> {:cont, {:ok, [expected | kept]}}
        {:error, why} -> {:halt, {:error, numbered(number, why)}}
      end
    end)
    |> case do
      {:ok, kept} -> {:ok, Enum.reverse(kept)}
      error -> error
    end
  end

  @doc """
  The check a row says while it is still being filled: as `expect/1` keeps it, else with what it says
  so far, which its own options refuse until it says enough.
  """
  @spec loose(map()) :: map()
  def loose(row) do
    case expected(row) do
      {:ok, expected} -> Map.delete(expected, "must")
      {:error, _why} -> started(row["rule"], row["path"], row["value"])
    end
  end

  @doc "What the check `check` still needs in the words of its row, or nil: enough, or no row's."
  @spec missing(map()) :: String.t() | nil
  def missing(%{"check" => key} = check) when key in @ours,
    do: check |> row() |> Enum.find_value(&needs/1)

  def missing(_others), do: nil

  @doc "What the value of a row still needs, in a sentence of its own, or nil when it is enough."
  @spec needs(map()) :: String.t() | nil
  def needs(%{"rule" => rule} = row) do
    case built(rule, "output", row) do
      {:ok, _check, _options} ->
        nil

      {:error, _why} when is_map_key(@lengths, rule) ->
        gettext("It needs a number, such as 60.")

      {:error, _why} when is_map_key(@lists, rule) ->
        gettext("It needs its texts, one a line.")

      {:error, _why} when is_map_key(@tools, rule) ->
        gettext("It needs the tool's name, such as workflows.list.")

      {:error, _why} ->
        gettext("It needs what it is compared with.")
    end
  end

  defp started(rule, path, _value) when is_map_key(@lists, rule),
    do: %{"check" => @lists[rule], "options" => %{"path" => path, "texts" => []}}

  # What was typed stays, a word too: the check is refused until it is a number.
  defp started(rule, path, value) when is_map_key(@lengths, rule) do
    {unit, bound} = @lengths[rule]
    options = %{"path" => path, "unit" => unit, bound => value || ""}
    %{"check" => "rule.length", "options" => options}
  end

  defp started(rule, _path, value) when is_map_key(@tools, rule),
    do: %{"check" => "rule.used", "options" => %{"tool" => value || "", "used" => @tools[rule]}}

  defp started("shape", _path, _value), do: %{"check" => "rule.shape", "options" => %{}}

  defp started(op, path, value),
    do: %{"check" => "rule.value", "options" => %{"path" => path, "op" => op, "value" => value}}

  defp numbered(number, why),
    do: plain("default", gettext_noop("Rule {$n}: {$why}"), n: number, why: why)

  defp expected(row) do
    rule = row["rule"] || "holds"

    with {:ok, path} <- path(rule, row["path"]),
         {:ok, check, options} <- built(rule, path, row) do
      {:ok,
       %{"check" => check, "options" => options, "must" => row["soft"] not in [true, "true"]}}
    end
  end

  defp path(_rule, path) when path in [nil, ""],
    do: {:error, gettext("say what it looks at.")}

  defp path(rule, "steps." <> rest = path) do
    case {rule in @steps, String.split(rest, ".")} do
      {true, [step | _value]} -> {:ok, step}
      {false, [_step]} -> {:error, gettext("pick a value of the step.")}
      {false, _value} -> {:ok, path}
    end
  end

  defp path(rule, _path) when rule in @steps,
    do: {:error, gettext("pick a step.")}

  defp path(_rule, path), do: {:ok, path}

  defp built("shape", step, _row), do: {:ok, "rule.shape", %{"step" => step}}
  defp built("acts", step, _row), do: {:ok, "rule.called", %{"step" => step, "called" => true}}

  defp built("acts_not", step, _row),
    do: {:ok, "rule.called", %{"step" => step, "called" => false}}

  defp built(rule, step, row) when is_map_key(@tools, rule) do
    case String.trim(row["value"] || "") do
      "" -> {:error, gettext("write the name of the tool.")}
      tool -> {:ok, "rule.used", %{"step" => step, "tool" => tool, "used" => @tools[rule]}}
    end
  end

  defp built(rule, path, row) when is_map_key(@lists, rule) do
    case for line <- String.split(row["value"] || "", "\n"),
             line = String.trim(line),
             line != "",
             do: line do
      [] -> {:error, gettext("write the texts, one a line.")}
      texts -> {:ok, @lists[rule], %{"path" => path, "texts" => texts}}
    end
  end

  defp built(rule, path, row) when is_map_key(@lengths, rule) do
    {unit, bound} = @lengths[rule]

    case Integer.parse(String.trim(row["value"] || "")) do
      {number, ""} when number >= 0 ->
        {:ok, "rule.length", %{"path" => path, "unit" => unit, bound => number}}

      _none ->
        {:error, gettext("write a whole number.")}
    end
  end

  defp built(op, path, row) do
    value = String.trim(row["value"] || "")

    cond do
      not Condition.valued?(op) ->
        {:ok, "rule.value", %{"path" => path, "op" => op}}

      value == "" ->
        {:error, gettext("say what it is compared with.")}

      true ->
        {:ok, "rule.value", %{"path" => path, "op" => op, "value" => value}}
    end
  end
end
