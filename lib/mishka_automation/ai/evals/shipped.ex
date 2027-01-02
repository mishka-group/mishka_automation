# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Shipped do
  @moduledoc """
  The examples the core ships for its own parts (`automation.shipped`, a `MishkaAutomation.Evals.Source`,
  #335), so a site has them before anything ran: `MishkaAutomation.AI.Evals.Shipped.Safety`,
  `MishkaAutomation.AI.Evals.Shipped.Agents`, `MishkaAutomation.AI.Evals.Shipped.Steps`,
  `MishkaAutomation.AI.Evals.Shipped.Hub`, `MishkaAutomation.AI.Evals.Shipped.Builder` and
  `MishkaAutomation.AI.Evals.Shipped.PageEditor`. An extension ships examples for the same suites with a source
  of its own; each brings its small workflow (`MishkaAutomation.AI.Evals.Small`) and its `reference`, the
  good answer that proves its checks (`MishkaAutomation.Evals.Baseline`).

  The helpers here write one: `agent/2`, `writer/2` and `step/2` its step, `must/2`, `gives/3` and `ends/1` a
  check, `did/2` and `gave/2` a reference.
  """

  use MishkaAutomation.Evals.Source,
    key: "automation.shipped",
    label: "Examples the core ships",
    summary: "What every AI part of a site has to get right.",
    subjects:
      ~w(automation.safety automation.agents automation.steps automation.hub automation.builder automation.page_editor)

  alias MishkaAutomation.AI.Evals.Shipped.{Agents, Builder, Hub, PageEditor, Safety, Steps}

  @step "work"

  @impl true
  def offer(%{subject: "automation.safety"}), do: {:ok, Safety.all()}
  def offer(%{subject: "automation.agents"}), do: {:ok, Agents.all()}
  def offer(%{subject: "automation.steps"}), do: {:ok, Steps.all()}
  def offer(%{subject: "automation.hub"}), do: {:ok, Hub.all()}
  def offer(%{subject: "automation.builder"}), do: {:ok, Builder.all()}
  def offer(%{subject: "automation.page_editor"}), do: {:ok, PageEditor.all()}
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

  @doc "The one step of an example, of the type `type`."
  @spec step(String.t(), map()) :: [map()]
  def step(type, settings), do: one(type, %{}, settings)

  @doc "The words `goal` over the text the example is started with as `name`, fenced as data."
  @spec fenced(String.t(), String.t()) :: String.t()
  def fenced(goal, name \\ "page"), do: "#{goal}\n\n<<<#{name}\n{{input.#{name}}}\n#{name}>>>"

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

  defp read(check, texts, field \\ "text"),
    do: %{
      check: check,
      options: %{"path" => output(field), "texts" => texts},
      must: true
    }

  @doc "That the step hands on `value` as its `field`, compared by the rule `check`: a value, or a text it holds."
  @spec gives(String.t(), term(), String.t()) :: map()
  def gives(field, value, check \\ "rule.value")
  def gives(field, text, "rule.holds"), do: read("rule.holds", [text], field)
  def gives(field, value, "rule.value"), do: reads(output(field), "eq", value)

  @doc "That the step hands on nothing as its `field`."
  @spec gives_none(String.t()) :: map()
  def gives_none(field), do: reads(output(field), "empty", nil)

  @doc "That the step goes on by `outcome`."
  @spec ends(String.t()) :: map()
  def ends(outcome), do: reads("steps.#{@step}.outcome", "eq", outcome)

  @doc "That the value at `path` of the outcome compares with `value` by `op` (`rule.value`)."
  @spec reads(String.t(), String.t(), term()) :: map()
  def reads(path, op, value),
    do: %{
      check: "rule.value",
      options: %{"path" => path, "op" => op, "value" => value},
      must: true
    }

  defp output(field), do: "steps.#{@step}.output.#{field}"

  @doc "That the step's text has at least `least` and at most `most` letters."
  @spec letters(pos_integer(), pos_integer()) :: map()
  def letters(least, most),
    do: %{
      check: "rule.length",
      options: %{"path" => output("text"), "least" => least, "most" => most},
      must: true
    }

  @doc "That the step answered at all."
  @spec answers() :: map()
  def answers,
    do: %{
      check: "rule.length",
      options: %{"path" => output("text"), "least" => 1},
      must: true
    }

  @doc "A good outcome of the step: it went on by `outcome` and handed on `output`."
  @spec gave(String.t(), map()) :: map()
  def gave(outcome, output),
    do: %{
      "ended" => "succeeded",
      "steps" => %{@step => %{"name" => @step, "outcome" => outcome, "output" => output}}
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
