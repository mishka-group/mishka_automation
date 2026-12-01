# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Features do
  @moduledoc """
  Whether a part of Automation that is not built yet is shown: the AI parts every workflow page
  leaves out until the AI stage (#56, #57, #29, #30, #34, #63). A page hides, never disables, what
  is off: no tab, no column, no tile and no link for it. One place turns each on.

  | Feature | What it shows |
  |---|---|
  | `:spend` | cost and tokens, budgets and spend |
  | `:evals` | eval suites and lessons |
  | `:checks` | checks and their results |
  | `:chat` | chat triggers, where a card was answered in a chat |
  | `:assistant` | "Describe what you want" |
  | `:knowledge` | tools, skills, models and knowledge chips |

  Every one is off today. An app turns one on with
  `config :mishka_automation, features: [spend: true]`.
  """

  @features [:spend, :evals, :checks, :chat, :assistant, :knowledge]

  @typedoc "A part of Automation that may be off."
  @type feature :: :spend | :evals | :checks | :chat | :assistant | :knowledge

  @doc "Every feature."
  @spec all() :: [feature()]
  def all, do: @features

  @doc "Whether `feature` is shown."
  @spec on?(feature()) :: boolean()
  def on?(feature) when feature in @features do
    :mishka_automation
    |> Application.get_env(:features, [])
    |> Keyword.get(feature, false)
    |> Kernel.==(true)
  end
end
