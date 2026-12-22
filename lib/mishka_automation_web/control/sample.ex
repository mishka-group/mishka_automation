# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.Sample do
  @moduledoc """
  What the Control room draws from samples, because it needs bots, coding agents, model
  providers, skills, checks or evals, none of which Automation records yet: the map's boxes of
  those parts. The tool calls a minute and the MCP hub's servers are real
  (`MishkaAutomationWeb.Control.Page.tool_calls/2` and `hub_servers/1`), and so are the model
  calls, the spend of the month, the Budgets box and a trace's tokens and cost
  (`MishkaAutomation.Spend.Page`). The teams of bots are the Overview's own samples
  (`MishkaAutomationWeb.Overview.Sample`), so both pages say the same.

  Each value is shaped as the real one will be; each function carries the `# TODO:` that says what
  makes it real, and `TODO.md` lists them under "Control room". The page marks every number and
  group drawn from here with the "Sample" chip (`MishkaAutomationWeb.Components.sample_chip/1`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Overview.Sample, as: OverviewSample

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

  @doc "The model providers, and the library's skills."
  # TODO: read the models from the usage rows and the skills from their rows
  @spec uses() :: %{providers: [map()], skills: map()}
  def uses do
    %{
      providers: [
        %{key: "anthropic", name: "Anthropic", sub: gettext("4 models"), n: "14,131"},
        %{key: "openai", name: "OpenAI", sub: gettext("2 models"), n: "212"}
      ],
      skills: %{n: "18"}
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

  @doc "A sum in dollars, with cents."
  @spec money(number()) :: String.t()
  def money(value), do: OverviewSample.money(value)

  @doc "What the Sample chip of a part says."
  @spec why(atom()) :: String.t()
  def why(:bots), do: OverviewSample.why(:bots)

  def why(:uses),
    do: gettext("Models and skills come with the AI plugins. These boxes are samples.")

  def why(:guards),
    do: gettext("Checks and evals come with the checks plugin. These boxes are samples.")
end
