# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.TypedKeys do
  @moduledoc """
  Keeps a key typed into the headers of a Call a web address step out of a draft: a draft is read
  by everyone who edits the workflow, by its versions, exports and agents, and a key belongs in a
  connection (`MishkaAutomation.StepType.Http`).

  Every door a step is written by asks it, with the words a publish refuses the same header with:

    * a change on the builder's canvas, whoever makes it (`refused/2`, from
      `MishkaAutomationWeb.Builder.Document.check/3`);
    * the Setup form while it is typed, which keeps the rest of what was typed (`left_out/2`, from
      `MishkaAutomation.Builder.Typed`);
    * a draft saved, started, copied or kept under a name
      (`MishkaAutomation.Resources.Changes.Draft.refuse_keys/3`).

  A header carries a key when its name says so (`MishkaAutomation.StepType.Http.secret_name?/1`)
  or its value has the shape of one (`MishkaCmsCore.Agent.SecretShapes`), less a value the run
  fills in (`{{…}}`). Headers that are no JSON yet, as they are half typed, are read as text. A
  key the same step held before is left alone: the Audit says it, and nothing is taken out by itself.
  """

  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Shapes
  alias MishkaAutomation.StepType.Http
  alias MishkaCmsCore.Agent.SecretShapes

  @named_in_text ~r/([\w-]+)\\?["']?\s*(?:=>|[:=])/

  @doc """
  The first step of `draft` whose headers carry a key that the step of the same id in `held` does
  not, with its place from 1 and the sentence to say; `nil` when there is none.
  """
  @spec refused(map() | nil, map() | nil) :: {map(), pos_integer(), String.t()} | nil
  def refused(draft, held) do
    before = Map.new(calls(held), fn {step, _n} -> {step["id"], headers(step)} end)

    Enum.find_value(calls(draft), fn {step, n} ->
      case left_out(headers(step), before[step["id"]]) do
        {_headers, nil} -> nil
        {_headers, name} -> {step, n, Http.secret_header(name)}
      end
    end)
  end

  @doc """
  `headers` without each one that carries a key `held` does not have, and the name of the first of
  them (`nil` when none does). A text that is no JSON yet is left out whole, for what `held` has.
  """
  @spec left_out(term(), term()) :: {term(), String.t() | nil}
  def left_out(headers, held) when is_map(headers) do
    held = if is_map(held), do: Shapes.to_data(held), else: %{}
    keyed = for {name, value} <- headers, key?(name, value), held[name] != value, do: name
    {Map.drop(headers, keyed), List.first(keyed)}
  end

  def left_out(text, text), do: {text, nil}

  def left_out(text, held) when is_binary(text) do
    names = for [_all, name] <- Regex.scan(@named_in_text, text), do: name

    shaped? = text |> String.split(["\"", "'"]) |> Enum.any?(&shaped?/1)

    case Enum.find(names, &Http.secret_name?/1) || (shaped? && (List.last(names) || "…")) do
      name when is_binary(name) -> {held, name}
      _none -> {text, nil}
    end
  end

  def left_out(other, _held), do: {other, nil}

  defp key?(name, value), do: Http.secret_name?(name) or shaped?(value)

  defp shaped?(value) when is_binary(value),
    do: not String.contains?(value, "{{") and SecretShapes.secret_shaped?(value)

  defp shaped?(_value), do: false

  defp calls(draft) do
    http = Plugins.key(Http)

    draft
    |> Kernel.||(%{})
    |> Shapes.to_data()
    |> Map.get("steps")
    |> List.wrap()
    |> Enum.with_index(1)
    |> Enum.filter(&match?({%{"type" => ^http}, _n}, &1))
  end

  defp headers(%{"settings" => %{"headers" => headers}}), do: headers
  defp headers(_step), do: nil
end
