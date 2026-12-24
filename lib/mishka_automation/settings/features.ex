# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.Features do
  @moduledoc """
  Whether a part of Automation is shown: the AI parts every workflow page left out until the AI
  stage (#56, #57, #29, #30, #34, #63). A page hides, never disables, what is off: no tab, no
  column, no tile and no link for it. One place turns each on or off.

  | Feature | What it shows |
  |---|---|
  | `:spend` | cost and tokens, budgets and spend |
  | `:evals` | the Evals page (#329), one suite's page and every pill that leads there |
  | `:checks` | Checks and learning (#41), its menu line and every link there |
  | `:chat` | chat triggers, where a card was answered in a chat |
  | `:assistant` | "Describe what you want" |
  | `:knowledge` | tools, skills, models and knowledge chips |

  Evals and Checks are on, the others are off. An app says otherwise with
  `config :mishka_automation, features: [spend: true, evals: false]`.
  """

  @on [:evals, :checks]
  @features [:spend, :evals, :checks, :chat, :assistant, :knowledge]

  @typedoc "A part of Automation that may be off."
  @type feature :: :spend | :evals | :checks | :chat | :assistant | :knowledge

  @doc "Every feature."
  @spec all() :: [feature()]
  def all, do: @features

  @doc "Whether `feature` is shown."
  @spec on?(feature()) :: boolean()
  def on?(feature) when feature in @features do
    set = Application.get_env(:mishka_automation, :features, [])
    Keyword.get(set, feature, feature in @on) == true
  end
end
