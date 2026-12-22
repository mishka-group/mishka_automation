# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Library.Sample do
  @moduledoc """
  What the Library (#35) and One tool (#64) draw from samples, because it needs evals or
  bots, which Automation does not have yet, or a count nobody reads yet: the evals button, and how
  many AI steps (#296) and bots may call a tool. The skills (`MishkaAutomation.Skills.library/1`, #262) and the AI step of "How one
  step is put together" (`MishkaAutomationWeb.Library.Anatomy`, #266) are real. Every value is shaped as the real one will be, so the page does not
  change when it is real. Each function carries the `# TODO:` that says what makes it real, and
  `TODO.md` lists them under "Library".

  The numbers of a tool are made from its name, so a tool always shows the same ones. How much a
  tool is used by workflows is real (`MishkaAutomation.Tools.Use`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc "The Evals button of the head: `{text, look}`."
  # TODO: count the Library's eval cases once eval suites exist
  @spec evals() :: String.t()
  def evals, do: gettext("Evals: {$pass} of {$all} pass", pass: 58, all: 62)

  @doc """
  How many AI steps and bots may call the tool `name`: `%{steps:, bots:}`, made from its name. The
  tool page's "One thing, used three ways" draws it under its "Sample" chip.
  """
  # TODO: count the agent steps that name a tool (#296), and the bots once they exist
  @spec ai_callers(String.t()) :: %{steps: non_neg_integer(), bots: non_neg_integer()}
  def ai_callers(name) do
    seed = :erlang.phash2(name, 997)
    %{steps: rem(seed, 90) + 2, bots: rem(seed, 4)}
  end
end
