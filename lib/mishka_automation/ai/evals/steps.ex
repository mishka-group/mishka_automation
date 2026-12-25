# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Steps do
  @moduledoc """
  The suite "Workflow steps" of a site (`automation.steps`, #335): each kind of step that asks a model once
  gives what it promises on the model in use, for an ordinary, an empty and a long text. A label is one of the
  step's own or "unsure", a field holds what the text says and stays empty when the text says nothing, and an
  answer names its note (`MishkaAutomation.AI.Evals.Small`). Its examples are shipped
  (`MishkaAutomation.AI.Evals.Shipped.Steps`), and an extension ships those of its own steps.

  An agent is tried by "Agents and tools" (`MishkaAutomation.AI.Evals.Agents`). Compare models is left out: it
  needs a judge on another model, which a site with one model does not have.
  """

  use MishkaAutomation.Evals.Subject,
    key: "automation.steps",
    label: "Workflow steps",
    summary:
      "Gives each AI step an ordinary, an empty and a long text, and reads what it hands on.",
    part: :steps,
    tries_models: true,
    work: "answers",
    tries: 3,
    seconds: 240,
    at_once: 2

  use MishkaAutomation.AI.Evals.Small
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  defdelegate jobs(suite), to: MishkaAutomation.AI.Evals.Small

  @impl true
  def suite,
    do: %{
      runs_on: :hand,
      name: gettext("Workflow steps"),
      proves: gettext("Each AI step hands on what it promises, also for an empty or a long text.")
    }
end
