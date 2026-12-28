# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Handed do
  @moduledoc """
  What each start hands its run under `input`, and the steps that read what theirs does not hand.

  A start says the names itself (`c:MishkaAutomation.TriggerType.gives/0`); a CMS event has its
  fields (`MishkaAutomation.Triggers.Events.field_paths/1`). A value of the workflow's own inputs is
  there for every start, or its run is refused (`start_input`).

  `findings/1` is read by the builder's Audit (`not_handed`) and by a publish, which is refused with
  the same words (`MishkaAutomation.Resources.Changes.Publish`). A version that is live is never held
  to it, so what runs keeps running. A CMS event whose fields are known is left out: the definition
  itself refuses such a read (`input_field`), as it does one of a start that gathers its events.

    * A start that says every name it hands, such as a schedule: a step on its line that reads
      another name would fail in each of its runs, so it is not published. A step behind a rule that
      asks whether the value is there is fine.
    * A start nobody knows the values of before they come, such as a webhook: one warning, for the
      names the workflow does not write down in its inputs. One whose line has a rule about its
      input sorts its calls itself, as the templates that hear GitHub do, and is not named. Beside other
      starts, only what a step they reach too reads is named: a step on this line alone was written for
      what this start brings, and the workflow's inputs would ask the others for it as well.
    * A start by hand asks the person for each name the steps read, so it is never named.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Triggers.{Events, Gather}
  alias MishkaAutomation.Workflow.Definition

  @typedoc "One thing to say: of the step `id`, or of the start at the place `trigger` when no step is named, with the names under `input` it `reads`."
  @type found :: %{
          id: String.t() | nil,
          name: String.t() | nil,
          trigger: pos_integer(),
          reads: [String.t()],
          message: String.t(),
          suggestion: String.t(),
          holds?: boolean()
        }

  @doc "The names `start` hands its run, `[]` when nobody knows them before it comes."
  @spec names(map()) :: [String.t()]
  def names(%{type: "event", settings: %{event: event}} = start) when is_binary(event) do
    if Gather.gathers?(start),
      do: [],
      else: event |> Events.field_paths() |> Enum.map(&(&1 |> String.split(".") |> hd()))
  end

  def names(%{type: type}) do
    given = given(type)
    if Enum.any?(given, &String.contains?(&1, "<")), do: [], else: given
  end

  defp given(type) do
    with {:ok, module} <- Plugins.fetch(:trigger_types, type),
         true <- function_exported?(module, :gives, 0) do
      Enum.map(module.gives(), & &1.name)
    else
      _says_nothing -> []
    end
  end

  @doc "What the starts of the built `definition` do not hand the steps after them."
  @spec findings(Definition.t()) :: [found()]
  def findings(%Definition{triggers: triggers} = definition) do
    data = Definition.dump(definition)
    pairs = Definition.pairs(definition.edges)
    declared = declared(definition.inputs)

    lines =
      for {%{entry: entry} = start, n} <- Enum.with_index(triggers, 1), is_binary(entry) do
        {start, n, Definition.reach(pairs, [entry])}
      end

    for {start, n, line} <- lines,
        start.type not in ["event", "manual"],
        steps = Enum.filter(data["steps"], &(&1["id"] in line)),
        others = for({_start, m, other} <- lines, m != n, do: other),
        found <- of_start(start, n, steps, declared, others),
        do: found
  end

  defp declared(%{fields: fields}), do: Enum.map(fields, & &1.name)
  defp declared(_no_shape), do: []

  defp of_start(start, n, steps, declared, others) do
    known = names(start)
    asked = Enum.flat_map(steps, &asked/1)

    read =
      for step <- steps,
          known != [] or shared?(step, others),
          paths = step |> read() |> Enum.reject(&(head(&1) in (known ++ declared ++ asked))),
          paths != [],
          do: {step, paths}

    if known == [] and Enum.any?(steps, &sorts?/1), do: [], else: said(start, n, known, read)
  end

  defp shared?(_step, []), do: true
  defp shared?(%{"id" => id}, others), do: Enum.any?(others, &(id in &1))

  # A rule about the input: which calls go on is the workflow's own to say.
  defp sorts?(%{"type" => "condition", "settings" => %{"rules" => [_one | _more] = rules}}),
    do: Enum.any?(rules, &match?(%{"path" => "input." <> _name}, &1))

  defp sorts?(_step), do: false

  defp read(step), do: for({"input." <> path, _at} <- Definition.uses(step), uniq: true, do: path)

  defp head(path), do: path |> String.split(".", parts: 2) |> hd()

  # The names a rule asks to be there, or not.
  defp asked(%{"type" => "condition", "settings" => %{"rules" => [_one | _more] = rules}}) do
    for %{"path" => "input." <> path, "op" => op} <- rules,
        op in ~w(empty not_empty),
        do: head(path)
  end

  defp asked(_step), do: []

  defp said(_start, _n, _known, []), do: []

  defp said(_start, n, [], read) do
    paths = read |> Enum.flat_map(&elem(&1, 1)) |> Enum.uniq()

    [
      %{
        id: nil,
        name: nil,
        trigger: n,
        reads: paths,
        holds?: false,
        message:
          gettext("Nobody knows before a call comes whether this start hands {$read}",
            read: listed(paths)
          ),
        suggestion:
          gettext(
            "Write these down in the workflow's inputs: then a start without them is refused at once, not at the step that reads them."
          )
      }
    ]
  end

  defp said(start, n, known, read) do
    for {step, paths} <- read do
      %{
        id: step["id"],
        name: step["name"],
        trigger: n,
        reads: paths,
        holds?: true,
        message:
          gettext("It reads {$read}, which the start \"{$start}\" does not hand",
            read: listed(paths),
            start: label(start)
          ),
        suggestion:
          gettext(
            "This start hands {$names}. Read the record in a step of its own first, give the workflow's inputs a default for it, or start the workflow another way.",
            names: listed(known)
          )
      }
    end
  end

  @doc "The name of the kind of `start`, as the builder's Library has it."
  @spec label(map()) :: String.t()
  def label(%{type: type}) do
    case Plugins.fetch(:trigger_types, type) do
      {:ok, module} -> module.info().label
      :error -> type
    end
  end

  @doc "The names under `input` as a sentence lists them."
  @spec listed([String.t()]) :: String.t()
  def listed(paths), do: Enum.map_join(paths, ", ", &("input." <> &1))
end
