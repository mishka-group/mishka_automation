# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Overview.Sample do
  @moduledoc """
  What the Overview (#27, board 2) draws from samples, because it needs bots, which Automation
  has not yet: the bots on duty and their teams' spend. The month's spend is real
  (`MishkaAutomation.Spend.Page.month/3`). Each value is shaped
  as the real one will be; each function carries the `# TODO:` that says what makes it real, and
  `TODO.md` lists them under "Overview". The page marks every block drawn from here with the
  "Sample" chip (`MishkaAutomationWeb.Components.sample_chip/1`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Trust.Sample, as: TrustSample

  @doc """
  The bots on duty: their teams, each `%{key:, name:, job:, spent:, cap:, pct:, held?:, tone:}`,
  and the line under the title.
  """
  # TODO: list the site's teams of bots, their wakes and spend once Automation has bots
  @spec teams() :: %{line: String.t(), teams: [map()]}
  def teams do
    %{
      line: gettext("4 teams · 12 role bots · 8 awake now"),
      teams: [
        team(
          "newsroom",
          gettext("Newsroom"),
          gettext("4 bots · from a link to a published post · L2"),
          14.60,
          40,
          :info
        ),
        team(
          "support",
          gettext("Support desk"),
          gettext("4 bots · answers what the docs answer · L1"),
          5.20,
          20,
          :ok
        ),
        team(
          "release",
          gettext("Release crew"),
          gettext("Held: the budget is reached · 3 bots · L3"),
          13.00,
          13,
          :warn
        ),
        team(
          "solo",
          gettext("On its own"),
          gettext("1 bot · the morning digest · L4"),
          0.20,
          2,
          :mute
        )
      ]
    }
  end

  defp team(key, name, job, spent, cap, tone) do
    %{
      key: key,
      name: name,
      job: job,
      spent: spent,
      cap: cap,
      pct: min(100, round(spent / cap * 100)),
      held?: spent >= cap,
      tone: tone
    }
  end

  @doc "What the Sample chip of a block says."
  @spec why(atom()) :: String.t()
  def why(:bots), do: gettext("Automation has no bots yet. These are samples.")

  def why(:cost),
    do:
      gettext(
        "A run's cost is priced from its steps until runs record what their models and tools cost."
      )

  @doc "A sum in dollars, with cents."
  @spec money(number()) :: String.t()
  def money(value), do: TrustSample.money(value, 2)
end
