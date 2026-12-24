# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.Answers do
  @moduledoc """
  What a workflow answered on an example in one short line, for a page that puts two versions beside
  each other (`MishkaAutomationWeb.Evals.PublishCheck`, `MishkaAutomationWeb.Evals.BesideLive`): the
  same fields in the same order and the same words for both.
  """

  alias MishkaAutomation.Evals.Check.Read
  alias MishkaAutomation.Evals.OfRun
  alias MishkaAutomation.Evals.Provide

  @doc """
  What the steps `ids` answered in the try of `result` that shows its state, a failed one, else the
  first; with `nil` every step a model answered. Nil when it kept no answer.

      iex> step = %{"name" => "Write", "output" => %{"title" => "Mugs", "tags" => ["blue", "new"]}}
      iex> tries = [%{"status" => "pass", "outcome" => %{"steps" => %{"write" => step}}}]
      iex> MishkaAutomationWeb.Evals.Answers.line(%{tries: tries}, ["write"])
      "tags: blue, new, title: Mugs"
      iex> MishkaAutomationWeb.Evals.Answers.line(nil, ["write"])
      nil
  """
  @spec line(map() | nil, [String.t()] | nil) :: String.t() | nil
  def line(%{tries: [_first | _rest] = tries}, ids) do
    try = Enum.find(tries, hd(tries), &(&1["status"] == "fail"))
    steps = get_in(try, ["outcome", "steps"]) || %{}

    for(
      id <- ids || model_steps(steps),
      %{"output" => %{}} = step <- [steps[id]],
      do: wrote(OfRun.wrote(step))
    )
    |> Enum.join(", ")
    |> Read.short()
    |> then(&if(&1 == "", do: nil, else: &1))
  end

  def line(_none, _ids), do: nil

  # One field needs no name.
  defp wrote(fields) when map_size(fields) == 1,
    do: fields |> Map.values() |> hd() |> Read.shown()

  defp wrote(fields), do: Read.shown(fields)

  defp model_steps(steps) do
    types = Provide.step_types()
    for {id, %{"type" => type}} <- Enum.sort(steps), type in types, do: id
  end
end
