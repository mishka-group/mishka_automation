# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.FactoryCard do
  @moduledoc """
  "Factory templates" of the page Coding agents (#40): the five workflows of the factory
  (`MishkaAutomation.Coding.Factory`). A card opens Templates with that template chosen; one nobody can
  use yet is pale with its reason, and counts no run.

  ## Test ids

  `agents-factory`, `agents-factory-card` (with `data-template`), `agents-factory-runs`,
  `agents-factory-why`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Template.Parts

  attr(:cards, :list,
    default: nil,
    doc: "`MishkaAutomation.Coding.Factory.read/1`, nil while it is read"
  )

  @doc "The card; nothing until its first read."
  def card(assigns) do
    ~H"""
    <Components.card
      :if={@cards}
      icon="layers"
      title={gettext("Factory templates")}
      sub={
        gettext(
          "Each is a workflow you can open in the builder. Runs that start by themselves use API keys."
        )
      }
      more={gettext("All templates")}
      more_navigate={Routes.templates_path()}
      testid="agents-factory"
    >
      <div class="grid grid-cols-5 gap-3 max-[1180px]:grid-cols-3 max-[760px]:grid-cols-2 max-[480px]:grid-cols-1">
        <.link
          :for={%{why: nil} = card <- @cards}
          navigate={Routes.templates_path(card.key)}
          class="mk-card block rounded-xl border border-[#ecebe6] bg-[#faf9f6] p-3.5 text-inherit no-underline"
          style={"order: #{place(@cards, card)}"}
          data-testid="agents-factory-card"
          data-template={card.key}
        >
          <.face card={card} />
        </.link>
        <div
          :for={%{why: "" <> _} = card <- @cards}
          class="rounded-xl border border-dashed border-[#dcdad3] bg-[#fcfbf9] p-3.5"
          style={"order: #{place(@cards, card)}"}
          data-testid="agents-factory-card"
          data-template={card.key}
        >
          <.face card={card} />
        </div>
      </div>
    </Components.card>
    """
  end

  # The five keep the design's order whichever of them may be used.
  defp place(cards, %{key: key}), do: Enum.find_index(cards, &(&1.key == key))

  attr(:card, :map, required: true)

  defp face(assigns) do
    {tile, ink} = Parts.tint(assigns.card.tint)
    assigns = assign(assigns, tile: tile, ink: ink)

    ~H"""
    <span class={["block", @card.why && "opacity-60"]}>
      <span class={["flex size-9 items-center justify-center rounded-[10px]", @tile, @ink]}>
        <Components.glyph name={@card.icon} size={17} />
      </span>
      <span class={[
        "mt-2.5 block text-[14px] font-semibold text-[#17161a]",
        Components.space_font()
      ]}>
        {@card.name}
      </span>
      <span class="mt-1 block min-h-[52px] text-[11.5px] font-medium leading-[1.5] text-[#5c5a54]">
        {@card.text}
      </span>
      <Parts.bars :if={@card.mix != []} mix={@card.mix} class="mt-[9px]" />
    </span>
    <span
      :if={@card.runs}
      class={["mt-[7px] block text-[10.5px] text-[#5c5a54]", Components.mono_font()]}
      data-testid="agents-factory-runs"
    >
      {gettext(
        ".input {$count :number}\n.match $count\n0 {{no run this week}}\none {{1 run this week}}\n* {{{$count} runs this week}}",
        count: @card.runs
      )}
    </span>
    <span
      :if={@card.why}
      class="mt-[7px] block text-[11px] font-bold text-[#6f6d68]"
      data-testid="agents-factory-why"
    >
      {@card.why}
    </span>
    """
  end
end
