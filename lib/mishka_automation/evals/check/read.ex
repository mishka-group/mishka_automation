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
  A value as a sentence shows it, cut when it is long.

      iex> MishkaAutomation.Evals.Check.Read.said("Billing")
      "Billing"
      iex> MishkaAutomation.Evals.Check.Read.said(%{"a" => 1})
      ~s({"a":1})
  """
  @spec said(term()) :: String.t()
  def said(value) when is_binary(value), do: value
  def said(value) when is_number(value) or is_boolean(value), do: to_string(value)
  def said(value), do: JSON.encode!(value)

  @doc "`said/1` in at most 80 letters."
  @spec short(term()) :: String.t()
  def short(value) do
    text = value |> said() |> String.replace(~r/\s+/u, " ") |> String.trim()
    if String.length(text) > 80, do: String.slice(text, 0, 79) <> "…", else: text
  end

  @doc "The last part of a path, as a sentence names it."
  @spec name(String.t()) :: String.t()
  def name(path), do: path |> String.split(".") |> List.last()
end
