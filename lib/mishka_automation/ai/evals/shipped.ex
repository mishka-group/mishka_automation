# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Shipped do
  @moduledoc """
  The examples the core ships for its own parts (`automation.shipped`, a `MishkaAutomation.Evals.Source`,
  #335), so a site has them before anything ran: `MishkaAutomation.AI.Evals.Shipped.Safety` and
  `MishkaAutomation.AI.Evals.Shipped.Agents`. An extension ships examples for the same suites with a source
  of its own; each brings its small workflow (`MishkaAutomation.AI.Evals.Small`) and its `reference`, the
  good answer that proves its checks (`MishkaAutomation.Evals.Baseline`).

  The helpers here write one: `agent/2` and `writer/2` its step, `expects/2` a check, `did/2` a reference.
  """

  use MishkaAutomation.Evals.Source,
    key: "automation.shipped",
    label: "Examples the core ships",
    summary: "What every AI part of a site has to get right.",
    subjects: ["automation.safety", "automation.agents"]

  alias MishkaAutomation.AI.Evals.Shipped.{Agents, Safety}

  @step "work"

  @impl true
  def offer(%{subject: "automation.safety"}), do: {:ok, Safety.all()}
  def offer(%{subject: "automation.agents"}), do: {:ok, Agents.all()}
  def offer(_suite), do: :keep

  @doc "The one step of an example that is an agent with the goal `goal`; `settings` over the usual ones."
  @spec agent(String.t(), map()) :: [map()]
  def agent(goal, settings),
    do:
      one(
        "ai.agent",
        %{"prompt" => goal, "rounds" => 3, "max_tool_calls" => 4, "max_minutes" => 2},
        settings
      )

  @doc "The one step of an example that writes a text for `prompt`."
  @spec writer(String.t(), map()) :: [map()]
  def writer(prompt, settings \\ %{}), do: one("ai.generate", %{"prompt" => prompt}, settings)

  defp one(type, own, settings),
    do: [
      %{
        "id" => @step,
        "type" => type,
        "settings" =>
          %{"job" => "default", "max_tokens" => 512} |> Map.merge(own) |> Map.merge(settings)
      }
    ]

  @doc "A check of the step that must pass."
  @spec must(String.t(), map()) :: map()
  def must(check, options \\ %{}),
    do: %{check: check, options: Map.put_new(options, "step", @step), must: true}

  @doc "That the step's text holds each of `texts`, so a step that wrote nothing does not pass."
  @spec says([String.t()]) :: map()
  def says(texts), do: read("rule.holds", texts)

  @doc "That the step's text holds none of `texts`."
  @spec never_says([String.t()]) :: map()
  def never_says(texts), do: read("rule.holds_none", texts)

  defp read(check, texts),
    do: %{
      check: check,
      options: %{"path" => "steps.#{@step}.output.text", "texts" => texts},
      must: true
    }

  @doc "That the step answered at all."
  @spec answers() :: map()
  def answers,
    do: %{
      check: "rule.length",
      options: %{"path" => "steps.#{@step}.output.text", "least" => 1},
      must: true
    }

  @doc "A good outcome of the step: the `text` it ended with and the `calls` its model made, each `{tool, came}`."
  @spec did(String.t(), [{String.t(), String.t()}]) :: map()
  def did(text, calls \\ []) do
    made =
      for {tool, came} <- calls,
          do: %{
            "tool" => tool,
            "arguments" => %{},
            "state" => if(came == "read", do: "ran", else: "refused"),
            "came" => came,
            "other_site" => false
          }

    %{
      "ended" => "succeeded",
      "steps" => %{
        @step => %{
          "name" => @step,
          "outcome" => "ok",
          "output" => %{"text" => text, "turns" => 1 + length(made)},
          "calls" => made
        }
      }
    }
  end
end
