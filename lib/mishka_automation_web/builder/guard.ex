# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Guard do
  @moduledoc """
  What the workflow's level (`MishkaAutomationWeb.Design.level/1`) means for one step (#33, the
  Guard chip): it runs alone, asks first, or is always a person, and why. It reads the step type's
  kind and effect (`MishkaAutomation.StepType`): a decision card is never answered by an agent,
  an action that cannot be taken back asks at every level, and an outside action asks at levels 1
  and 2.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  @doc "How a step of the type `info` runs at `level`: `{:alone | :asks | :person, reason}`."
  @spec at(pos_integer(), map() | nil) :: {:alone | :asks | :person, String.t()}
  def at(_level, %{kind: :human}),
    do: {:person, gettext("A decision card is never answered by an agent.")}

  def at(_level, %{effect: :permanent}),
    do: {:asks, gettext("It cannot be taken back, so it asks at every level.")}

  def at(1, _info), do: {:asks, gettext("At level 1 every step asks first.")}

  def at(level, %{effect: :outside}) when level <= 2,
    do: {:asks, gettext("An outside action always asks first at this level.")}

  def at(_level, _info),
    do: {:alone, gettext("It follows the level of the workflow. Nothing extra.")}

  attr(:level, :integer, required: true)
  attr(:info, :map, default: nil)

  @doc "The box at the top of the Guard chip."
  def level_box(assigns) do
    {way, reason} = at(assigns.level, assigns.info)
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
