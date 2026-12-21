# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Prompt do
  @moduledoc """
  What an AI step sends (#259): a stable prefix, then the run's values.

    * `system/2`: the step's own task (a classify step's labels, an extract step's fields), its
      `instructions` and its skills, joined in that order and sent as written, with nothing of
      the run in them. Two runs of one step send the same bytes, so the provider's prompt cache
      reads them (`MishkaAutomation.AI.Call` marks the system prompt for it).
    * `messages/2`: the step's `prompt` as the one user message, its `{{path}}` placeholders
      filled from the run's data (`MishkaAutomation.StepType.Helpers.written/2`): the only part
      that changes from run to run.
  """

  alias MishkaAutomation.StepType.Helpers

  @doc """
  The system prompt of a step with `settings` and its own `task` (nil for none): the task, the
  instructions and the skills, each left out when empty.

      iex> MishkaAutomation.AI.Prompt.system(%{instructions: "Be short.", skills: []}, "Label it.")
      "Label it.\\n\\nBe short."
  """
  @spec system(map(), String.t() | nil) :: String.t()
  def system(settings, task) do
    [task, settings.instructions, skills(settings.skills)]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n\n")
  end

  # TODO: send each named skill's SKILL.md text once skills are rows (#262)
  defp skills(_keys), do: nil

  @doc """
  The messages of a step with `settings`, for the run's `data`: its prompt, filled.

      iex> MishkaAutomation.AI.Prompt.messages(%{prompt: "Order {{input.id}}"}, %{"input" => %{"id" => 7}})
      [%{role: "user", content: "Order 7"}]
  """
  @spec messages(map(), map()) :: [%{role: String.t(), content: String.t()}]
  def messages(settings, data),
    do: [%{role: "user", content: Helpers.written(settings.prompt, data)}]
end
