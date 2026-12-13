# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.Sample do
  @moduledoc """
  What the Control room draws from samples, because it needs AI steps, bots, coding agents, model
  providers, the MCP hub, skills, knowledge, checks or evals, none of which Automation records
  yet: two vital signs (model calls and tool calls a minute) and the map's boxes of those parts.
  The spend of the month and the teams of bots are the Overview's own samples
  (`MishkaAutomationWeb.Overview.Sample`), so both pages say the same.

  Each value is shaped as the real one will be; each function carries the `# TODO:` that says what
  makes it real, and `TODO.md` lists them under "Control room". The page marks every number and
  group drawn from here with the "Sample" chip (`MishkaAutomationWeb.Components.sample_chip/1`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Overview.Sample, as: OverviewSample

  @doc "The model calls of the last minute, their tokens, and twelve spans of ten seconds."
  # TODO: count the model calls and their tokens from the AI steps plugin's usage rows
  @spec model_calls() :: %{
          count: non_neg_integer(),
          tokens: non_neg_integer(),
          spans: [integer()]
        }
  def model_calls,
    do: %{count: 16, tokens: 49_334, spans: [3, 1, 2, 4, 2, 1, 3, 2, 4, 1, 2, 3]}

  @doc "The tool calls of the last minute, how many were slow or failed, and twelve spans."
  # TODO: count the tool calls of the last minute from the hub's call log (HubCall) and the steps' calls
  @spec tool_calls() :: %{count: non_neg_integer(), bad: non_neg_integer(), spans: [integer()]}
  def tool_calls, do: %{count: 23, bad: 4, spans: [2, 3, 2, 2, 4, 3, 2, 3, 2, 2, 5, 3]}

  @doc "The spend of this month, as the Overview says it."
  @spec month() :: map()
  def month, do: OverviewSample.month()

  @doc """
  The teams of bots, each with its bots (`%{name:, state:}`, `state` `:awake`, `:asleep` or
  `:held`), and the coding agents' machines.
  """
  # TODO: list the site's teams, their bots and the coding agents' machines once Automation has them
  @spec done_by() :: %{teams: [map()], machines: [map()]}
  def done_by do
    bots = %{
      "newsroom" => [:awake, :awake, :asleep, :awake],
      "support" => [:awake, :awake, :awake, :awake],
      "release" => [:held, :held, :held],
      "solo" => [:awake]
    }

    teams =
      for team <- OverviewSample.teams().teams do
        Map.put(team, :bots, Map.fetch!(bots, team.key))
      end

    %{
      teams: teams,
      machines: [
        %{key: "server", name: gettext("Server runner"), sub: gettext("3 sessions"), n: "3"},
        %{key: "laptop", name: gettext("A laptop"), sub: gettext("1 task claimed"), n: "1"}
      ]
    }
  end

  # NarratorDoc matches words inside others ("providers" and "servers"), not a doc that restates the name.
  # credo:disable-for-next-line ExSlop.Check.Readability.NarratorDoc
  @doc "The model providers, the MCP hub's servers, and the library's skills and knowledge."
  # TODO: read the providers, the hub's servers, skills and knowledge once the AI plugins add them
  @spec uses() :: %{providers: [map()], servers: [map()], skills: map(), knowledge: map()}
  def uses do
    %{
      providers: [
        %{key: "anthropic", name: "Anthropic", sub: gettext("4 models"), n: "14,131"},
        %{key: "openai", name: "OpenAI", sub: gettext("2 models"), n: "212"}
      ],
      servers: [
        %{key: "cms", name: gettext("Mishka CMS"), n: "24", state: :ok},
        %{key: "github", name: "GitHub", n: "11", state: :ok},
        %{key: "shop", name: gettext("Internal shop API"), n: "7", state: :warn}
      ],
      skills: %{n: "18"},
      knowledge: %{n: "4"}
    }
  end

  @doc "The guards no part of Automation records yet: checks and evals."
  # TODO: read the checks' findings and the eval suites once the checks plugin records them
  @spec guards() :: %{checks: map(), evals: map()}
  def guards,
    do: %{
      checks: %{findings: 10, new: 3, packs: 4},
      evals: %{suites: 9, cases: 412, passing: 396, worse: 1}
    }

  @doc "The tokens and the cost of a run of `steps` steps, as its trace shows them."
  # TODO: a trace's tokens and cost come from the AI steps plugin's usage rows of the run
  @spec trace_usage(non_neg_integer()) :: %{tokens: String.t(), cost: String.t()}
  def trace_usage(steps) do
    tokens = max(steps, 1) * 1_640
    cost = tokens * 0.0000031

    %{
      tokens: MishkaAutomationWeb.Overview.Parts.number(tokens),
      cost: "$" <> :erlang.float_to_binary(cost, decimals: 4)
    }
  end

  @doc "A sum in dollars, with cents."
  @spec money(number()) :: String.t()
  def money(value), do: OverviewSample.money(value)

  @doc "What the Sample chip of a part says."
  @spec why(atom()) :: String.t()
  def why(:calls),
    do: gettext("Model and tool calls come with the AI steps plugin. These numbers are samples.")

  def why(:usage),
    do: gettext("Tokens and cost come with the AI steps plugin. This number is a sample.")

  def why(:spend), do: OverviewSample.why(:spend)
  def why(:bots), do: OverviewSample.why(:bots)

  def why(:uses),
    do:
      gettext(
        "Models, the MCP hub, skills and knowledge come with the AI plugins. These boxes are samples."
      )

  def why(:guards),
    do: gettext("Checks and evals come with the checks plugin. These boxes are samples.")
end
