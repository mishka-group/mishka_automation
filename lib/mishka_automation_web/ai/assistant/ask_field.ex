# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Assistant.AskField do
  @moduledoc """
  The box of the Assistant tab (`MishkaAutomation.AI.Builder.AskAssistant`), a mishka_gervaz field
  type drawn as the board Editor draws it: its label, three rows to write in and Send. It is the
  answer box of a question the assistant asked back when the form's `defaults` say so (`answers?`).
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaGervaz.Form.Behaviours.FieldType
  @workflow MishkaAutomationWeb.Builder.WorkflowKind.key()

  @impl true
  def render(assigns, _field) do
    answers? = assigns.state.defaults[:answers?] == true
    assigns = assign(assigns, text: to_string(assigns.value || ""), answers?: answers?)

    ~H"""
    <div
      data-role="automation-own-label"
      class="rounded-[12px] border border-(--pb-border) bg-(--pb-float) px-3 py-2.5 focus-within:border-(--pb-focus)"
    >
      <label for={@id} class="block text-[10.5px] font-bold text-(--pb-text-hint)">
        {if @answers?, do: gettext("Your answer"), else: gettext("Ask for a change")}
      </label>
      <textarea
        id={@id}
        name={@name}
        rows="3"
        maxlength="4000"
        disabled={@disabled}
        phx-debounce="300"
        placeholder={placeholder(@answers?, @state.defaults[:document])}
        data-testid="assistant-box"
        class="mt-1.5 box-border w-full resize-none border-none bg-transparent p-0 text-[12.5px] font-medium leading-[1.5] text-(--pb-ink) outline-none focus:ring-0 placeholder:text-(--pb-text-hint) max-md:text-[16px]"
      >{"\n" <> @text}</textarea>
      <div class="flex justify-end">
        <button
          type="submit"
          data-testid="assistant-send"
          class="h-8 rounded-[9px] border-none bg-[linear-gradient(140deg,var(--pb-focus-from-2),var(--pb-focus))] px-3.5 text-[12px] font-bold text-(--pb-on-signal) hover:opacity-95 phx-submit-loading:opacity-60 max-md:h-11"
        >
          {gettext("Send")}
        </button>
      </div>
    </div>
    """
  end

  defp placeholder(true, _document), do: gettext("Answer in your own words")

  defp placeholder(false, document) do
    case document do
      %{kind: kind} when kind != @workflow ->
        gettext("Describe what should be different")

      _workflow ->
        gettext("Describe a change, or ask it to build a whole workflow from one sentence")
    end
  end

  @impl true
  def default_ui, do: %{type: :textarea}
end
