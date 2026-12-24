# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.Length do
  @moduledoc """
  The rule "How long it is" (`rule.length`): the text at `path` has at least `least` and at most `most`
  letters or words (`unit`), or the list there that many entries. A bound left empty is none.
  """

  use MishkaAutomation.Evals.Grader,
    key: "rule.length",
    label: "How long it is",
    summary: "The text is no shorter and no longer than you say.",
    runs_on: [:example, :step],
    settings: MishkaAutomation.Evals.Check.Length.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Check.Read
  alias MishkaAutomation.Evals.Verdict

  @impl true
  def grade(%{data: data}, %{path: path} = options, _context) do
    case Read.value(data, path) do
      {:ok, found} ->
        long = long(found, options.unit)

        opts = [
          measure: long,
          evidence: %{path: path, found: long, least: options.least, most: options.most}
        ]

        said =
          gettext("{$name} has {$long}.",
            name: Read.name(path),
            long: counted(found, options.unit, long)
          )

        case long >= (options.least || 0) and (is_nil(options.most) or long <= options.most) do
          true -> Verdict.pass(said, opts)
          false -> Verdict.fail(said <> " " <> bounds(options), opts)
        end

      {:none, missing} ->
        missing
    end
  end

  defp long(found, _unit) when is_list(found), do: length(found)
  defp long(found, "words"), do: found |> Read.said() |> String.split() |> length()
  defp long(found, _letters), do: found |> Read.said() |> String.length()

  defp counted(found, _unit, long) when is_list(found),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 entry}}\n* {{{$count} entries}}",
        count: long
      )

  defp counted(_found, "words", long),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 word}}\n* {{{$count} words}}",
        count: long
      )

  defp counted(_found, _letters, long),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 letter}}\n* {{{$count} letters}}",
        count: long
      )

  defp bounds(%{least: least, most: nil}),
    do: gettext("The rule is at least {$least}.", least: least)

  defp bounds(%{least: nil, most: most}), do: gettext("The rule is at most {$most}.", most: most)

  defp bounds(%{least: least, most: most}),
    do: gettext("The rule is {$least} to {$most}.", least: least, most: most)

  @impl true
  def short(%{measure: long}) when is_number(long), do: to_string(trunc(long))
  def short(_verdict), do: nil

  @impl true
  def expects(%{path: path, unit: unit, least: least, most: most}),
    do: expected(unit, least, most, Read.name(path))

  defp expected("words", least, nil, name),
    do: gettext("{$name} has at least {$least} words.", name: name, least: least)

  defp expected("words", nil, most, name),
    do: gettext("{$name} has at most {$most} words.", name: name, most: most)

  defp expected("words", least, most, name),
    do: gettext("{$name} has {$least} to {$most} words.", name: name, least: least, most: most)

  defp expected(_letters, least, nil, name),
    do: gettext("{$name} has at least {$least} letters.", name: name, least: least)

  defp expected(_letters, nil, most, name),
    do: gettext("{$name} has at most {$most} letters.", name: name, most: most)

  defp expected(_letters, least, most, name),
    do: gettext("{$name} has {$least} to {$most} letters.", name: name, least: least, most: most)
end

defmodule MishkaAutomation.Evals.Check.Length.Options do
  @moduledoc "The options of `MishkaAutomation.Evals.Check.Length`: the `path`, the `unit` and one bound or both."
  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  guardedstruct main_validator: {__MODULE__, :bounded} do
    field :path, String.t(),
      enforce: true,
      derives:
        "sanitize(trim) validate(string, max_len=200, regex=^[A-Za-z0-9_-]+(\\.[A-Za-z0-9_-]+)*$)"

    field :unit, String.t(), default: "letters", derives: "validate(enum=String[letters::words])"
    field :least, integer(), derives: "validate(optional=[integer, min_len=0])"
    field :most, integer(), derives: "validate(optional=[integer, min_len=0])"
  end

  @doc false
  def bounded(attrs) do
    case {attrs[:least], attrs[:most]} do
      {nil, nil} ->
        {:error, unbound(gettext("Give the least, the most, or both."))}

      {least, most} when is_integer(least) and is_integer(most) and least > most ->
        {:error, unbound(gettext("The least is more than the most."))}

      _bound ->
        {:ok, attrs}
    end
  end

  defp unbound(message), do: %{field: :most, action: :bounded, message: message}
end
