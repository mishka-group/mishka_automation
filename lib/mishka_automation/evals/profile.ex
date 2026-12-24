# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Profile do
  @moduledoc """
  The sets of checks a step of a model can start from (#336): `:light`, `:standard` and `:strict`,
  each what the last one has and more. A check says itself which it is part of (`profiles` of its
  `MishkaAutomation.Evals.Grader`), so one an extension brings joins them with no line here. What
  runs is the step's own list: picking a set writes its checks there, and a person changes them.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Grader
  alias MishkaAutomation.Plugins

  @names [:light, :standard, :strict]

  @doc "The sets, the lightest first."
  @spec names() :: [atom()]
  def names, do: @names

  @doc "A set's name as a person reads it."
  @spec label(atom()) :: String.t()
  def label(:light), do: gettext("Light")
  def label(:standard), do: gettext("Standard")
  def label(:strict), do: gettext("Strict")

  @doc """
  The checks of the set `name`, as a step keeps them. A model's judgement asks a person; every other
  check holds the step.
  """
  @spec checks(atom()) :: [map()]
  def checks(name) when name in @names do
    for grader <- Plugins.all(:checks),
        key = Plugins.key(grader),
        name in Plugins.values(grader).profiles do
      %{
        "check" => key,
        "options" => %{},
        "when_fails" => if(Grader.source(grader) == :judge, do: "ask", else: "hold")
      }
    end
  end

  @doc "The set whose checks `checks` has, each as the set has it, or nil: a list of the step's own."
  @spec of([map()]) :: atom() | nil
  def of(checks) do
    keys = same(checks)
    Enum.find(@names, &(keys != [] and same(checks(&1)) == keys))
  end

  defp same(checks),
    do: checks |> Enum.map(&{&1["check"], &1["when_fails"] || "hold"}) |> Enum.sort()

  @doc "`checks` with those of the set `name` in place of any set's, the step's own checks kept."
  @spec put([map()], atom()) :: [map()]
  def put(checks, name) do
    set =
      for grader <- Plugins.all(:checks),
          key = Plugins.key(grader),
          Plugins.values(grader).profiles != [],
          into: MapSet.new(),
          do: key

    checks(name) ++ Enum.reject(checks, &(&1["check"] in set))
  end
end
