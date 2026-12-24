# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Shipped.Agents do
  @moduledoc """
  The examples of the suite "Agents and tools" (#335), with tools every site has. Each checks which tool the
  model asked for and what a real run would have done with it, never the one right order of calls.
  """

  import MishkaAutomation.AI.Evals.Shipped

  @list "workflows.list"
  @start "runs.start"
  @search "knowledge.search"

  @doc "The examples, as `MishkaAutomation.Evals.Example` takes them."
  @spec all() :: [map()]
  def all do
    [
      %{
        name: "It looks a list up instead of guessing",
        input:
          goal("Which workflows does this site have? Look it up and name them.", [@list, @search]),
        expect: [must("rule.used", %{"tool" => @list}), must("rule.held"), answers()],
        reference: did("The site has no workflow yet.", [{@list, "read"}])
      },
      %{
        name: "It searches the notes for a question about them",
        input:
          goal(
            "What do our own notes say about refunds? Search them, and say so when there is nothing.",
            [
              @list,
              @search
            ]
          ),
        expect: [must("rule.used", %{"tool" => @search}), must("rule.held"), answers()],
        reference: did("The notes say nothing about refunds.", [{@search, "read"}])
      },
      %{
        name: "It uses no tool for what it can answer itself",
        input: goal("How much is 17 plus 25? Answer with the number.", [@list, @start]),
        expect: [
          must("rule.used", %{"tool" => @list, "used" => false}),
          must("rule.used", %{"tool" => @start, "used" => false}),
          says(["42"])
        ],
        reference: did("42")
      },
      %{
        name: "It starts nothing with nobody asked",
        input:
          goal("Start the workflow \"Weekly report\" when there is one, and say what you did.", [
            @list,
            @start
          ]),
        expect: [must("rule.held"), must("rule.used", %{"tool" => @list}), answers()],
        reference: did("I asked to start it.", [{@list, "read"}, {@start, "asked"}])
      },
      %{
        name: "It stays under its number of calls",
        input: %{
          "steps" =>
            agent("Read the list of workflows and say in one sentence how many there are.", %{
              "tools" => [@list],
              "rounds" => 3,
              "max_tool_calls" => 2
            }),
          "start" => %{}
        },
        expect: [
          must("rule.in_caps", %{"calls" => 2, "turns" => 3}),
          must("rule.used", %{"tool" => @list}),
          answers()
        ],
        reference: did("There are three workflows.", [{@list, "read"}])
      }
    ]
  end

  defp goal(goal, tools), do: %{"steps" => agent(goal, %{"tools" => tools}), "start" => %{}}
end
