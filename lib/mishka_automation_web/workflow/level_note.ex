# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.LevelNote do
  @moduledoc """
  What level 1 means for one workflow, said once on its page: how many of its steps ask a person, so
  nobody is surprised by the second card of a run. Nothing from level 2 on, for an archived workflow
  and for one with no step that asks.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomation.Workflow.Draft

  attr(:workflow, :map, required: true)

  @spec line(map()) :: Phoenix.LiveView.Rendered.t()
  def line(assigns) do
    assigns = assign(assigns, :asking, asking(assigns.workflow))

    ~H"""
    <p
      :if={@asking > 0}
      class="m-0 text-[12.5px] font-medium text-[#6f6d68]"
      data-testid="workflow-level-note"
    >
      {gettext(
        ".input {$count :number}\n.match $count\none {{Level 1 asks before every step: 1 step of this workflow asks.}}\n* {{Level 1 asks before every step: {$count} steps of this workflow ask.}}",
        count: @asking
      )}
    </p>
    """
  end

  @doc """
  How many steps of `workflow` ask a person at level 1, in the live version or in the draft before the
  first publish: those that ask by themselves, and those the level asks for with no yes on their way.
  """
  @spec asking(%{required(:level) => 1..4, optional(atom()) => term()}) :: non_neg_integer()
  def asking(%{level: 1, state: state, site_id: site_id} = workflow) when state != :archived do
    definition = definition(workflow)
    steps = Map.new(definition["steps"] || [], &{&1["id"], &1})
    ways = Gate.ways(definition)
    said_yes = Map.new(steps, fn {id, _step} -> {id, %{"outcome" => "approved"}} end)

    Enum.count(steps, fn {id, step} ->
      facts = Gate.of(step, site_id)

      facts.kind == :human or
        Gate.decide(1, facts, Gate.covered?(id, steps, ways, said_yes)) == :ask
    end)
  end

  def asking(_runs_some_alone), do: 0

  defp definition(%{live_version: %{definition: %{"steps" => [_ | _]} = live}}), do: live

  defp definition(%{draft: %{} = draft, site_id: site_id}) do
    case Draft.compile(draft, site_id) do
      {:ok, built} -> built
      {:error, _unfinished} -> %{}
    end
  end

  defp definition(_empty), do: %{}
end
