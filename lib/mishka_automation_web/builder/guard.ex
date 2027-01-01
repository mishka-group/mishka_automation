# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Guard do
  @moduledoc """
  What the workflow's level (`MishkaAutomationWeb.Design.level/1`) means for one step (#33, the
  Guard chip): it runs alone, asks first, or is always a person, and why. It reads the engine's own
  rule (`MishkaAutomation.Trust.Gate`) from what the step does and its risk class, so
  the chip says what the engine does: a decision card is never answered by an agent, a risk class
  asks at every level, an outside action or one that cannot be taken back asks at levels 1 and 2,
  and at level 1 every step that acts asks first. A step that only steers the run never asks.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.WhatChanged
  alias MishkaAutomation.Trust.Gate

  @doc """
  How a step of the type `info` runs at `level`: `{:alone | :asks | :person, reason}`. With the
  step's own map (`step`, its `"settings"` and its own `"effect"`), it reads what that step does,
  as the engine does: an HTTP GET only reads, a "Use a CMS tool" step does what its tool does on
  `site_id`, and a step set stricter asks sooner.
  """
  @spec at(pos_integer(), map() | nil, map() | nil, String.t() | nil) ::
          {:alone | :asks | :person, String.t()}
  def at(level, info, step \\ nil, site_id \\ nil),
    do: held(level, info, facts(info, step, site_id))

  @doc """
  What a step of the type `info` does on `site_id` (`MishkaAutomation.Trust.Gate`), as `held/3`
  takes it: with the step's own map a step that calls a tool is read by that tool, which is one query
  for a tool of an outside server. nil for a step with no type.
  """
  @spec facts(map() | nil, map() | nil, String.t() | nil) :: map() | nil
  def facts(nil, _step, _site_id), do: nil

  def facts(%{key: type}, %{} = step, site_id) when is_binary(type),
    do: step |> Map.put("type", type) |> Gate.of(site_id)

  def facts(info, step, _site_id), do: Gate.facts(step, info)

  @doc "How a step of the type `info` that does `facts` runs at `level`, and why."
  @spec held(pos_integer(), map() | nil, map() | nil) :: {:alone | :asks | :person, String.t()}
  def held(_level, %{kind: :human}, _facts),
    do: {:person, gettext("A decision card is never answered by an agent.")}

  def held(_level, nil, _facts), do: alone()
  def held(level, _info, facts), do: way(level, Gate.cell(level, facts), facts)

  defp way(_level, :wait, %{risk_class: class}) when is_binary(class),
    do: {:asks, gettext("It falls in a risk class, so it asks at every level.")}

  defp way(1, :wait, _facts), do: {:asks, gettext("At level 1 every step asks first.")}

  defp way(_level, :wait, %{effect: :outside, publishes: false}),
    do: {:asks, gettext("An outside action always asks first at this level.")}

  defp way(_level, :wait, _facts),
    do: {:asks, gettext("It cannot be taken back, so it asks first at this level.")}

  defp way(_level, :unsure, _facts),
    do:
      {:asks,
       gettext(
         "It asks first at this level, until a confidence plugin can say how sure a step is."
       )}

  defp way(_level, _runs, _facts), do: alone()

  defp alone, do: {:alone, gettext("It follows the level of the workflow. Nothing extra.")}

  attr(:level, :integer, required: true)
  attr(:info, :map, default: nil)
  attr(:facts, :map, default: nil, doc: "What the step does (`facts/3`).")
  attr(:step, :map, default: %{}, doc: "The step's own map, for what it says of itself.")

  @doc "The box at the top of the Guard chip."
  def level_box(assigns) do
    {way, reason} = held(assigns.level, assigns.info, assigns.facts)
    assigns = assign(assigns, way: way, reason: reason)

    ~H"""
    <div
      data-testid="step-guard-box"
      data-way={@way}
      class="mb-3 rounded-[12px] border border-(--pb-focus-line-5) bg-(--pb-focus-soft) px-3 py-2.5"
    >
      <p class="m-0 text-[12.5px] font-bold text-(--pb-focus)">
        {gettext("At level {$level} this step: {$way}", level: @level, way: way_words(@way))}
      </p>
      <p class="m-0 mt-0.5 text-[11.5px] font-medium text-(--pb-text-3)">{@reason}</p>
      <.own_words step={@step} class="mt-1" />
      <p class="m-0 mt-1 text-[11px] font-semibold text-(--pb-text-hint)">
        {gettext("A step can be stricter than the level, never looser.")}
      </p>
    </div>
    """
  end

  attr(:step, :map, default: %{}, doc: "The step's own map.")
  attr(:class, :string, default: nil)

  @doc "What a step says of itself, so why it is held more strictly than its type; nothing without."
  def own_words(assigns) do
    assigns = assign(assigns, :own, WhatChanged.own_words(assigns.step))

    ~H"""
    <p
      :if={@own != []}
      data-testid="step-own-words"
      class={["m-0 text-[11.5px] font-medium text-(--pb-text-3)", @class]}
    >
      {gettext("This step says of itself: {$words}. The Code view changes it.",
        words: Enum.join(@own, ", ")
      )}
    </p>
    """
  end

  defp way_words(:alone), do: gettext("runs alone")
  defp way_words(:asks), do: gettext("asks first")
  defp way_words(:person), do: gettext("always a person")
end
