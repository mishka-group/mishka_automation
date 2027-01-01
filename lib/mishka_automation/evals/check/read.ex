# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.Read do
  @moduledoc """
  How the rules read a value of an outcome (#330): by its path, the one the Builder offers and a
  Choose a path rule reads (`steps.write.output.title`,
  `MishkaAutomation.StepType.Condition.read/2`).

  A path with nothing at it never passes and never fails by itself: the rule has "no result" and says
  what is missing. Only a run that failed fails it, with what the run failed at, since the work did
  not reach the value.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Verdict
  alias MishkaAutomation.StepType.Condition

  @doc "What `path` holds in `data`, else the verdict of a rule that has nothing to read."
  @spec value(map(), String.t()) :: {:ok, term()} | {:none, Verdict.answer()}
  def value(data, path) do
    case Condition.read(data, path) do
      nil -> {:none, missing(data, path)}
      value -> {:ok, value}
    end
  end

  @doc "The text `path` holds in `data`: a list or a map as its JSON."
  @spec text(map(), String.t()) :: {:ok, String.t()} | {:none, Verdict.answer()}
  def text(data, path) do
    with {:ok, value} <- value(data, path), do: {:ok, said(value)}
  end

  @doc "What `read` says of the tool calls of the step `id` (`MishkaAutomation.Evals.Calls`), or that it did not run."
  @spec calls(map(), String.t(), ([map()] -> Verdict.answer())) :: Verdict.answer()
  def calls(data, id, read) do
    case get_in(data, ["steps", id]) do
      nil -> missing(data, "steps." <> id)
      step -> read.(step["calls"] || [])
    end
  end

  @doc "What `judge` says of a text that could be read, or no result and why it could not."
  @spec known({:ok, term()} | {:error, String.t()}, (term() -> Verdict.answer())) ::
          Verdict.answer()
  def known({:ok, read}, judge), do: judge.(read)
  def known({:error, sentence}, _judge), do: Verdict.no_result(sentence)

  @doc "The verdict of a rule about something that is not there."
  @spec missing(map(), String.t()) :: Verdict.answer()
  def missing(%{"failed" => failed}, path),
    do: failed |> stopped() |> Verdict.fail(evidence: %{path: path})

  def missing(_data, path),
    do:
      Verdict.no_result(gettext("There is no value at {$path}.", path: path),
        evidence: %{path: path}
      )

  @doc "What a failed run says, by the step it failed at."
  @spec stopped(map()) :: String.t()
  def stopped(%{"name" => nil, "said" => said}),
    do: gettext("The run failed: {$said}", said: said || "")

  def stopped(%{"name" => name, "said" => said}),
    do: gettext("The run failed at {$step}: {$said}", step: name, said: said || "")

  @doc """
  A value as a rule reads it: a text as it is, a list or a map as its JSON.

      iex> MishkaAutomation.Evals.Check.Read.said("Billing")
      "Billing"
      iex> MishkaAutomation.Evals.Check.Read.said(%{"a" => 1})
      ~s({"a":1})
  """
  @spec said(term()) :: String.t()
  def said(value) when is_binary(value), do: value
  def said(value) when is_number(value) or is_boolean(value), do: to_string(value)
  def said(value), do: JSON.encode!(value)

  @doc """
  A value as a person reads it: a list's items and a map's fields side by side, what is empty left out.

      iex> MishkaAutomation.Evals.Check.Read.shown(%{"file" => nil, "text" => "A blue mug", "tags" => ["a", "b"]})
      "tags: a, b, text: A blue mug"
      iex> MishkaAutomation.Evals.Check.Read.shown([%{"point" => "350 ml"}, nil, "12 euros"])
      "point: 350 ml, 12 euros"
  """
  @spec shown(term()) :: String.t()
  def shown(value) when is_list(value),
    do: value |> Enum.reject(&empty?/1) |> Enum.map_join(", ", &shown/1)

  def shown(value) when is_map(value) do
    value
    |> Enum.reject(fn {_name, value} -> empty?(value) end)
    |> Enum.sort()
    |> Enum.map_join(", ", fn {name, value} -> "#{name}: #{shown(value)}" end)
  end

  def shown(nil), do: ""
  def shown(value), do: said(value)

  @doc "Whether there is nothing in `value` for a person to read."
  @spec empty?(term()) :: boolean()
  def empty?(value), do: value in [nil, "", [], %{}]

  @doc "`shown/1` in at most 80 letters."
  @spec short(term()) :: String.t()
  def short(value) do
    text = value |> shown() |> String.replace(~r/\s+/u, " ") |> String.trim()
    if String.length(text) > 80, do: String.slice(text, 0, 79) <> "…", else: text
  end

  @doc "The last part of a path, as a sentence names it."
  @spec name(String.t()) :: String.t()
  def name(path), do: path |> String.split(".") |> List.last()
end
