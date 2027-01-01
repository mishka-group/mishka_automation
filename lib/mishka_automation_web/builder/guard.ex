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

  A step that will read words from outside the site says what that changes (`outside/2`,
  `MishkaAutomation.Guard.Ahead`): that it asks at every level, and what would let it run alone, or why the level
  still decides. It says "may", since only a run knows who wrote.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.WhatChanged
  alias MishkaAutomation.Guard.{Ahead, Said, Trusted, Words}
  alias MishkaAutomation.{Plugins, StepType}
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

  @doc """
  What is known of each step of `draft` that will read words from outside the site, by its id
  (`t:MishkaAutomation.Guard.Ahead.step/0`). `workflow_id` is its workflow's. Whether the site trusts its sources is read
  only for a draft that starts by a webhook or names a connection (`MishkaAutomation.Guard.Trusted.of/3`).
  """
  @spec outside(map(), String.t() | nil, String.t() | nil) :: %{String.t() => Ahead.step()}
  def outside(draft, site_id, workflow_id),
    do: Ahead.steps(draft, site_id, Trusted.of(draft, site_id, workflow_id))

  @doc "The ids of the steps of `draft` that ask a person for the words from outside they use, its `trusted` sources known."
  @spec asking(map(), String.t() | nil, Trusted.t()) :: [String.t()]
  def asking(draft, site_id, trusted),
    do: for({id, %{held: [_one | _more]}} <- Ahead.steps(draft, site_id, trusted), do: id)

  @doc """
  How a step that `held/3` lets run `way`, for `reason`, runs with what is known of the words from outside it will read
  (`outside/3`, nil for none).
  """
  @spec with_outside({way, String.t()}, Ahead.step() | nil) :: {way | :asks, String.t()}
        when way: :alone | :asks | :person
  def with_outside({:person, _reason} = said, _outside), do: said

  def with_outside(_by_its_level, %{held: [_one | _more] = marks, hold: hold}),
    do: {:asks, asks(hold, marks)}

  def with_outside(said, _holds_nothing), do: said

  defp asks({:address, _text}, _marks),
    do:
      gettext(
        "Words from outside decide where this call goes, so a person looks at the address first, at every level."
      )

  defp asks({:sends, _paths}, marks),
    do:
      gettext(
        "This step asks first, at every level. It hands words somebody outside the site may have written ({$doors}) to another server.",
        doors: Said.doors(marks)
      )

  defp asks(_any_word, marks),
    do:
      gettext(
        "This step asks first, at every level. It uses words somebody outside the site may have written ({$doors}) and sends them outside the site, or cannot be taken back.",
        doors: Said.doors(marks)
      )

  # What else a step that will read such words says: what to change, or why its level decides.
  defp more(nil, _info, _facts, _step), do: nil

  defp more(%{held: [_one | _more], hold: hold}, _info, _facts, _step)
       when hold in [:always, :permanent],
       do:
         gettext(
           "To let it run alone: use a sorted answer (a label, a yes or no, a number, a date) instead of the text, or send it only to people of this site."
         )

  defp more(%{held: [_one | _more]}, _info, _facts, _step), do: nil

  defp more(%{read: marks}, info, facts, step) do
    case {Words.strangers(marks), info} do
      {[], _info} ->
        gettext("These words come through {$sources}. They count as the site's own.",
          sources: Said.doors(marks)
        )

      {_strangers, %{kind: :agent}} ->
        gettext(
          "It reads words from outside the site. Each tool that changes something or reaches outside asks first, at every level."
        )

      {_strangers, %{key: key}} ->
        by_its_level(key, facts, step)

      _no_type ->
        nil
    end
  end

  defp by_its_level(key, facts, step) do
    cond do
      sorts?(key, step) ->
        gettext(
          "Its sorted answers are yours again: a step that uses only them runs by the level. Its text stays the writer's."
        )

      StepType.reaches(Map.put(step, "type", key)) == :own_people ->
        gettext(
          "It uses words from outside the site and sends them only to people of this site, so the level decides. The email says which part came from outside."
        )

      facts != nil and Gate.kind(facts) == "undoable" ->
        gettext(
          "It uses words from outside the site. It can be taken back, so the level decides."
        )

      true ->
        nil
    end
  end

  defp sorts?(key, step) do
    with {:ok, module} <- Plugins.fetch(:step_types, key),
         true <- function_exported?(module, :typed, 1),
         do: module.typed(step["settings"] || %{}) != %{},
         else: (_sorts_nothing -> false)
  end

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

  attr(:outside, :map,
    default: nil,
    doc: "What is known of the words from outside it reads (`outside/3`)."
  )

  @doc "The box at the top of the Guard chip."
  def level_box(assigns) do
    %{level: level, info: info, facts: facts, outside: outside} = assigns
    {way, reason} = level |> held(info, facts) |> with_outside(outside)

    assigns =
      assign(assigns,
        way: way,
        reason: reason,
        more: if(way != :person, do: more(outside, info, facts, assigns.step || %{}))
      )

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
      <p
        :if={@more}
        data-testid="step-guard-outside"
        class="m-0 mt-1 text-[11.5px] font-medium text-(--pb-text-3)"
      >
        {@more}
      </p>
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
