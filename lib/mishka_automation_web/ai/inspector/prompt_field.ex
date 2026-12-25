# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Inspector.PromptField do
  @moduledoc """
  The prompt box of an AI step (`MishkaAutomation.AI.Builder.PromptSetup`), a mishka_gervaz field
  type drawn as the board Editor draws it: its label with the prompt's size in tokens at the right,
  the box, and under it "+ Value from a step", "+ Skill" and "Improve it with the assistant".

  The question of an Answer from notes step (`ai.answer`) is the same box with "+ Value from a step"
  alone: its prompt is the step's own, so there is none to improve.

  "Versions and tests" leads to this prompt under Prompt versions on Checks and learning, with its cases
  (`MishkaAutomationWeb.Checks.Versions`), for a person who may open that page.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  alias MishkaAutomation.Skills
  alias MishkaAutomationWeb.AI.StepInspector
  alias MishkaAutomationWeb.Builder.Parts

  @impl true
  def render(assigns, field) do
    defaults = assigns.state.defaults
    text = to_string(assigns.value || "")

    assigns =
      assign(assigns,
        text: text,
        tokens: Skills.tokens(text),
        question?: field.name == :question,
        agent?: defaults[:settings_module] |> StepInspector.agent?(),
        rail: defaults[:rail],
        versions: defaults[:versions],
        inspector: defaults[:inspector]
      )

    ~H"""
    <div data-role="automation-own-label">
      <div class="mb-1.5 flex items-center justify-between gap-2">
        <label for={@id} class="text-[10.5px] font-bold text-(--pb-text-hint)">
          {named(@question?, @agent?)}
        </label>
        <span
          class="font-mono text-[10.5px] text-(--pb-text-hint)"
          data-testid="ai-prompt-tokens"
        >
          {gettext(
            ".input {$count :number}\n.match $count\none {{about 1 token}}\n* {{about {$count} tokens}}",
            count: @tokens
          )}
        </span>
      </div>
      <textarea
        id={@id}
        name={@name}
        rows={if @question?, do: 2, else: 5}
        disabled={@disabled}
        phx-debounce="300"
        data-testid="ai-prompt"
        class="box-border w-full resize-y rounded-[11px] border border-(--pb-focus-line-5) bg-(--pb-float) px-[13px] py-[11px] text-[12.5px] font-medium leading-[1.6] text-(--pb-ink) outline-none focus:border-(--pb-focus)"
      >{"\n" <> @text}</textarea>
      <div
        :if={not @disabled and is_binary(@rail)}
        class="mt-[7px] flex flex-wrap items-center gap-1.5"
      >
        <Parts.small id="step-value-pick" click="open" value="value_pick" target={@rail}>
          {gettext("+ Value from a step")}
        </Parts.small>
        <Parts.small :if={not @question?} id="step-add-skill" click="add_skill" target={@inspector}>
          {gettext("+ Skill")}
        </Parts.small>
        <Parts.small
          :if={not @question?}
          id="step-ask-assistant"
          click={Phoenix.LiveView.JS.push("set_rail_tab", value: %{tab: "assistant"})}
        >
          {gettext("Improve it with the assistant")}
        </Parts.small>
        <.link
          :if={is_binary(@versions)}
          navigate={@versions}
          class="ms-auto text-[11px] font-extrabold text-(--pb-focus) no-underline"
          data-testid="ai-prompt-versions"
        >
          {gettext("Versions and tests")}
        </.link>
      </div>
    </div>
    """
  end

  defp named(true, _agent?), do: gettext("The question")
  defp named(_question?, true), do: gettext("The goal")
  defp named(_question?, _agent?), do: gettext("Prompt")

  @impl true
  def default_ui, do: %{type: :textarea}
end
