# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.EditorHelp do
  @moduledoc """
  What every code box of the builder offers while someone types (#449), from one source:

    * the values of earlier steps, the same ones "+ Value from a step" offers
      (`MishkaAutomationWeb.Builder.Values`);
    * the names the place has of its own: `item` and `index` inside a For each, `round` in a
      loop;
    * the words of the language at that place (`MishkaAutomation.Script.Help.completions/2`).

  It is made in two steps. `place/3` reads the open draft's graph when a box is chosen, with no
  query. `entries/3` writes it for the language the box holds, each path the language's own way
  (`MishkaAutomation.ScriptLanguages.path/2`). Both hold names, paths and kinds, never a value of
  a setting or of a run, so no secret can be in the help.

  A box's place is one of:

    * `:script`: the code of the step `id`, which reads everything through `input()`;
    * `:loop`: the expression of a loop leaving the top-level group `id`;
    * `:expression`: a group's Done when, which reads only its six counts.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Script.Help
  alias MishkaAutomation.ScriptLanguages
  alias MishkaAutomationWeb.Builder.Values
  alias MishkaCmsBuilder.Graph

  @cap 300

  @typedoc "A box's place in a draft: the values it may read and the names it has of its own."
  @type place :: %{
          place: :script | :expression | :loop,
          values: [Values.value()],
          each?: boolean(),
          round?: boolean()
        }

  @typedoc """
  One completion of the code editor: `label` is what is written, `detail` its kind, `info` a line
  and a small example, `section` the heading it stands under, a lower `rank` first.
  """
  @type entry :: %{
          label: String.t(),
          type: String.t(),
          detail: String.t(),
          info: String.t(),
          section: %{name: String.t(), rank: non_neg_integer()}
        }

  @doc "The most entries one box is handed."
  @spec cap() :: pos_integer()
  def cap, do: @cap

  @doc "The place of a box: `id` is the step of `:script`, the group a `:loop` leaves."
  @spec place(:script | :expression | :loop, Graph.t() | nil, String.t() | nil) :: place()
  def place(:script, %Graph{} = graph, id) do
    %{
      place: :script,
      values: graph |> Values.earlier(id) |> Values.nearest(graph, id),
      each?: Values.each?(graph, id),
      round?: Values.looped?(graph, id)
    }
  end

  def place(:loop, %Graph{} = graph, id) do
    values = graph |> Values.after_group(id) |> Values.nearest(graph, id)
    %{bare(:loop) | values: values}
  end

  def place(place, _graph, _id), do: bare(place)

  @doc """
  The completions of a box at `place`, in the language of `language` (none is Lua) on `site_id`:
  the place's own names, the values with the nearest steps first, what the trigger started with
  and the language's words. At most `cap/0`; `cut?` says that farther steps were left out.
  """
  @spec entries(place(), String.t() | nil, String.t() | nil) :: %{
          entries: [entry()],
          cut?: boolean()
        }
  def entries(%{place: place} = here, language, site_id) do
    written = writer(place, ScriptLanguages.key(language))
    lua? = ScriptLanguages.key(language) == ScriptLanguages.default()
    own = own(here, written)
    words = words(place, site_id, lua?)
    {started, steps} = Enum.split_with(here.values, &is_nil(&1.from_id))

    ranks =
      steps |> Enum.map(& &1.from_id) |> Enum.uniq() |> Enum.with_index(1) |> Map.new()

    started = Enum.map(started, &value(&1, written, lua?, map_size(ranks) + 1))
    room = max(@cap - length(own) - length(words) - length(started), 0)
    {kept, left} = Enum.split(steps, room)
    kept = Enum.map(kept, &value(&1, written, lua?, ranks[&1.from_id]))

    %{entries: Enum.take(own ++ kept ++ started ++ words, @cap), cut?: left != []}
  end

  defp bare(place), do: %{place: place, values: [], each?: false, round?: false}

  # A script reads the run's data as `input()`; an expression has it as names of its own.
  defp writer(:script, language), do: &("input()." <> ScriptLanguages.path(language, &1))
  defp writer(_expression, language), do: &ScriptLanguages.path(language, &1)

  defp own(here, written) do
    each =
      if here.each? do
        section = %{name: gettext("In this For each"), rank: 0}

        [
          entry(
            written.("item"),
            any(),
            gettext("The item of the list this time is for."),
            section
          ),
          entry(
            written.("index"),
            number(),
            gettext("Which item this is, counted from 0."),
            section
          )
        ]
      else
        []
      end

    round =
      if here.round? do
        section = %{name: gettext("In this loop"), rank: 0}
        info = gettext("How many times this step has run, 1 the first time.")
        [entry(written.("round"), number(), info, section)]
      else
        []
      end

    each ++ round
  end

  defp value(value, written, lua?, rank) do
    label = written.(value.path)

    told =
      value.doc || gettext("What {$step} gives.", step: value.from)

    info =
      case lua? do
        true -> told <> " " <> gettext("For example: {$example}", example: example(value, label))
        false -> told
      end

    entry(label, words_of(value.kind), info, %{name: value.from, rank: rank})
  end

  defp example(%{kind: "number"}, label), do: label <> " > 10"
  defp example(%{kind: "text"}, label), do: label <> ~s( == "yes")
  defp example(%{kind: "true | false"}, label), do: label <> " == true"
  defp example(%{kind: "[…]"}, label), do: "#" <> label <> " > 0"
  defp example(_other, label), do: label <> " ~= nil"

  # The words of the place: what a script may call, an expression's names or a Done when's counts.
  defp words(place, site_id, lua?) do
    section = %{name: gettext("Words you can use"), rank: 1000}

    for word <- Help.completions(place, site_id) do
      word
      |> Map.put_new_lazy(:detail, fn -> word_detail(word) end)
      |> Map.put(:info, word_info(word, lua?))
      |> Map.put(:section, section)
    end
  end

  defp word_detail(%{type: "function"}), do: gettext("function")
  defp word_detail(%{label: label}) when label in ~w(input steps trigger run), do: group()
  defp word_detail(_count), do: number()

  defp word_info(%{label: label} = word, lua?) do
    told = word[:info] || gettext("A function a plugin adds.")

    case {lua?, word_example(label)} do
      {true, example} when is_binary(example) ->
        told <> " " <> gettext("For example: {$example}", example: example)

      _none ->
        told
    end
  end

  defp word_example("round"), do: "round < 3"
  defp word_example("total"), do: "ok == total"
  defp word_example("needed"), do: "ok >= needed"
  defp word_example("ok"), do: "ok >= 2"
  defp word_example("refused"), do: "refused == 0"
  defp word_example("failed"), do: "failed == 0"
  defp word_example("open"), do: "open == 0"
  defp word_example("run"), do: "run.number > 1"
  defp word_example(_other), do: nil

  defp entry(label, detail, info, section),
    do: %{label: label, type: "variable", detail: detail, info: info, section: section}

  defp words_of("text"), do: gettext("text")
  defp words_of("number"), do: number()
  defp words_of("true | false"), do: gettext("yes or no")
  defp words_of("{…}"), do: group()
  defp words_of("[…]"), do: gettext("a list")
  defp words_of(_any), do: any()

  defp number, do: gettext("number")
  defp group, do: gettext("a group of values")
  defp any, do: gettext("any value")
end
