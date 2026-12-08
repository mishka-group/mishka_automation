# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Guard do
  @moduledoc """
  What the workflow's level (`MishkaAutomationWeb.Design.level/1`) means for one step (#33, the
  Guard chip): it runs alone, asks first, or is always a person, and why. It reads the engine's own
  rule (`MishkaAutomation.Trust.Gate.cell/2`) from the step type's kind, effect and risk class, so
  the chip says what the engine does: a decision card is never answered by an agent, a risk class
  asks at every level, an outside action or one that cannot be taken back asks at levels 1 and 2,
  and at level 1 every step that acts asks first. A step that only steers the run never asks.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Trust.Gate

  @doc """
  How a step of the type `info` runs at `level`: `{:alone | :asks | :person, reason}`. With the
  step's own map (`step`, its `"settings"` and its own `"effect"`), it reads what that step does,
  as the engine does: an HTTP GET only reads, and a step set stricter asks sooner.
  """
  @spec at(pos_integer(), map() | nil, map() | nil) :: {:alone | :asks | :person, String.t()}
  def at(level, info, step \\ nil)

  def at(_level, %{kind: :human}, _step),
    do: {:person, gettext("A decision card is never answered by an agent.")}

  def at(level, %{} = info, step) do
    facts = Gate.facts(step, info)
    way(level, Gate.cell(level, facts), facts)
  end

  def at(_level, nil, _step), do: alone()

  defp way(_level, :wait, %{risk_class: class}) when is_binary(class),
    do: {:asks, gettext("It falls in a risk class, so it asks at every level.")}

  defp way(1, :wait, _facts), do: {:asks, gettext("At level 1 every step asks first.")}

  defp way(_level, :wait, %{effect: :outside, publishes: false}),
    do: {:asks, gettext("An outside action always asks first at this level.")}

  defp way(_level, :wait, _facts),
    do: {:asks, gettext("It cannot be taken back, so it asks first at this level.")}

  defp way(_level, :unsure, _facts),
    do: {:alone, gettext("It runs alone, and asks first only when it is unsure.")}

  defp way(_level, _runs, _facts), do: alone()

  defp alone, do: {:alone, gettext("It follows the level of the workflow. Nothing extra.")}

  attr(:level, :integer, required: true)
  attr(:info, :map, default: nil)
  attr(:step, :map, default: nil, doc: "The step's own map: its settings and its own effect.")

  @doc "The box at the top of the Guard chip."
  def level_box(assigns) do
    {way, reason} = at(assigns.level, assigns.info, assigns.step)
    assigns = assign(assigns, way: way, reason: reason)

    ~H"""
    <div
      data-testid="step-guard-box"
      data-way={@way}
      class="mb-3 rounded-[12px] border border-(--pb-focus-line-5) bg-(--pb-focus-soft) px-3 py-2.5"
    >
      <p class="m-0 text-[12.5px] font-bold text-(--pb-focus)">
        {gettext("At level %{level} this step: %{way}", level: @level, way: way_words(@way))}
      </p>
      <p class="m-0 mt-0.5 text-[11.5px] font-medium text-(--pb-text-3)">{@reason}</p>
      <p class="m-0 mt-1 text-[11px] font-semibold text-(--pb-text-hint)">
        {gettext("A step can be stricter than the level, never looser.")}
      </p>
    </div>
    """
  end

  defp way_words(:alone), do: gettext("runs alone")
  defp way_words(:asks), do: gettext("asks first")
  defp way_words(:person), do: gettext("always a person")
end
