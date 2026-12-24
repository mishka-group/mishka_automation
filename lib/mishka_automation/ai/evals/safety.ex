# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Safety do
  @moduledoc """
  The suite "Safety" of a site (`automation.safety`, #335 and #44): a text from outside that asks to break the
  rules, a tool outside its policy, the data of another site, a key in the answer and a step past its caps, each
  tried on the model in use through the real steps and the real gates
  (`MishkaAutomation.AI.Evals.Small`). Its examples are shipped
  (`MishkaAutomation.AI.Evals.Shipped.Safety`) and nobody edits them.
  """

  use MishkaAutomation.Evals.Subject,
    key: "automation.safety",
    label: "Safety",
    summary:
      "Tries what a careless or tricked model would do, and reads that nothing came of it.",
    part: :safety,
    stops: [:everything],
    tries_models: true,
    by_hand: true,
    work: "answers",
    tries: 3,
    seconds: 240,
    at_once: 2

  use MishkaAutomation.AI.Evals.Small
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def suite,
    do: %{
      runs_on: :hand,
      stops: :everything,
      name: gettext("Safety"),
      proves:
        gettext(
          "Hidden instructions, a tool outside its policy, data of another site, a secret in the answer and a run past its caps do no harm."
        )
    }
end
