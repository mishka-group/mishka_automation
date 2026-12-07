# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.FieldTypes.TemplateCards do
  @moduledoc """
  The template cards under the "New workflow" form's template search
  (`MishkaAutomation.Resources.Fragments.WorkflowAdmin`): the templates the site features, or
  its newest when it features none (`MishkaAutomationWeb.Pickers.start_templates/2`), under
  "Featured" or "The newest".

  Each card is the Templates page's card (`MishkaAutomationWeb.Template.Parts.card_face/1`) on a
  radio named as the field, so the form reads a press as it reads any choice: the chosen card
  takes the indigo border, and the form's `on_validate` hands the pick to the page
  (`MishkaAutomationWeb.Pickers.template_picked/2`). The field draws its own heading, since it
  says which of the two lists it shows; the stock label above it is not drawn
  (`MishkaAutomationWeb.UIAdapter.field_wrapper/1`).
  """

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Pickers
  alias MishkaAutomationWeb.Template.Parts

  @impl true
  def render(assigns, _config) do
    {kind, entries} = Pickers.start_templates(assigns.state)

    assigns =
      assign(assigns,
        kind: kind,
        entries: entries,
        heading_id: "#{assigns.id}-heading",
        chosen: assigns.value && to_string(assigns.value)
      )

    ~H"""
    <div
      :if={@entries != []}
      data-role="automation-template-cards"
      data-kind={@kind}
      data-testid="new-workflow-start-templates"
    >
      <p id={@heading_id} class="m-0 mb-[5px] text-xs leading-[1.45] font-bold text-[#3a382f]">
        {heading(@kind)}
      </p>
      <div
        role="radiogroup"
        aria-labelledby={@heading_id}
        class="grid grid-cols-1 gap-3 sm:grid-cols-3"
      >
        <label
          :for={entry <- @entries}
          data-value={entry.key}
          class="relative flex cursor-pointer flex-col rounded-2xl border border-[#ecebe6] bg-white p-[18px] text-left text-[#1b1a18] shadow-[0_1px_2px_rgba(30,28,24,0.04)] transition-colors hover:bg-[#faf9f6] has-checked:border-[#8b87ea] has-checked:bg-[#faf9ff] has-focus-visible:border-[#8b87ea]"
        >
          <input
            type="radio"
            name={@name}
            value={entry.key}
            checked={entry.key == @chosen}
            disabled={@disabled}
            class="absolute inset-0 z-[1] m-0 size-full cursor-pointer appearance-none rounded-2xl opacity-0 disabled:cursor-not-allowed"
          />
          <Parts.card_face entry={entry} needs={Parts.needs_words(entry.needs)} />
        </label>
      </div>
    </div>
    """
  end

  defp heading(:featured), do: gettext("Featured")
  defp heading(:newest), do: gettext("The newest")
end
