# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Step.SessionCard do
  @moduledoc """
  What a Coding agent step (`MishkaAutomation.Coding.Step.Session`) would do, for the card a person
  lets it run on: the task in words, what goes with it and who may take it. A secret in the run's
  values is hidden, as everywhere on a card (`MishkaAutomation.Tools.Handed`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.StepType.Helpers
  alias MishkaAutomation.Tools.Handed

  @doc "The card of a step with `settings` in a run whose data is in `context`."
  @spec card(struct(), map()) :: map()
  def card(settings, context) do
    data = context[:data] || %{}
    place = gettext("What the agent gets")
    request = said(settings, Lines.received(data))

    %{
      prompt: gettext("A task for a coding agent"),
      body: request |> Handed.lines(place) |> Enum.join("\n"),
      look: Handed.listed(request, place),
      handed: settings |> said(data) |> Enum.map(&Tuple.to_list/1) |> Handed.seal()
    }
  end

  defp said(settings, data) do
    values = Map.new(settings.input || [], &{&1.name, &1.value})

    for {name, value} <- [
          {gettext("Task"), Helpers.written(settings.task, data)},
          {gettext("Values"), Helpers.filled(values, data)},
          {gettext("Skills"), Enum.join(settings.skills || [], ", ")},
          {gettext("Repository"), settings.repository},
          {gettext("Starts from the branch"), Helpers.written(settings.from, data)},
          {gettext("Who may take it"), who(settings)}
        ],
        value not in [nil, "", %{}],
        do: {name, value}
  end

  defp who(%{machine: "" <> _id}),
    do: gettext("The one machine the step names, and no other.")

  defp who(%{agent: key, trusted: true}),
    do:
      plain("default", gettext_noop("{$agent}, on any machine of its project."),
        agent: agent(key)
      )

  defp who(%{agent: key}),
    do:
      plain(
        "default",
        gettext_noop(
          "{$agent}, on a machine of its project. Words from outside the site go only to one with a strict sandbox."
        ),
        agent: agent(key)
      )

  defp agent(none) when none in [nil, ""], do: gettext("Any coding agent")

  defp agent(key) do
    case Plugins.fetch(:coding_agents, key) do
      {:ok, module} -> module.info().label
      :error -> key
    end
  end
end
