# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Assistant.AskField do
  @moduledoc """
  The box of the Assistant tab (`MishkaAutomation.AI.Builder.AskAssistant`), a mishka_gervaz field
  type: starters that fill it (in the page editor), the box, what the message is about with the way to mean
  all of what is open, and Send. It is the answer box of a question the assistant asked back when the
  form's `defaults` say so (`answers?`); then it has no starters.

  A starter is written after what stands in the box, through the form's own `validate`, so nothing typed
  is lost and the words stay the person's to change. On a low screen they go once there is a talk
  (`started?`), which needs the room.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.AI.Assistant.Talk
  alias MishkaCmsBuilderWeb.Live.Panels
  alias Phoenix.LiveView.JS

  @behaviour MishkaGervaz.Form.Behaviours.FieldType
  @workflow MishkaAutomationWeb.Builder.WorkflowKind.key()

  @impl true
  def render(assigns, _field) do
    defaults = assigns.state.defaults

    assigns =
      assign(assigns,
        text: to_string(assigns.value || ""),
        answers?: defaults[:answers?] == true,
        about: defaults[:about],
        tab: defaults[:tab],
        started?: defaults[:started?] == true,
        workflow?: match?(%{kind: @workflow}, defaults[:document])
      )

    ~H"""
    <div data-role="automation-own-label" class="flex min-w-0 flex-col gap-[9px]">
      <div
        :if={not @workflow? and not @answers?}
        id={@id <> "-starters"}
        phx-hook="PbDragScroll"
        role="group"
        aria-label={gettext("Starters")}
        class={[
          "flex cursor-grab select-none gap-[5px] overflow-x-auto [scrollbar-width:none] [&::-webkit-scrollbar]:hidden",
          @started? && "[@media(max-height:760px)_or_(max-width:767px)]:hidden"
        ]}
      >
        <button
          :for={starter <- starters()}
          type="button"
          phx-click={fill(@field.form.name, @text, starter, @myself)}
          data-testid="assistant-chip"
          class="h-[26px] flex-none whitespace-nowrap rounded-[20px] border border-(--pb-border) bg-(--pb-subtle) px-2.5 text-[11px] font-semibold text-(--pb-text-3) hover:border-(--pb-focus-line) hover:text-(--pb-focus) max-md:h-11 max-md:px-4"
        >
          {starter}
        </button>
      </div>
      <div class="rounded-[13px] border border-(--pb-border) bg-(--pb-subtle) p-2.5 focus-within:border-(--pb-focus-line-3) focus-within:bg-(--pb-float)">
        <label
          for={@id}
          class={if @answers?, do: "block text-[10.5px] font-bold text-(--pb-focus)", else: "sr-only"}
        >
          {if @answers?, do: gettext("Your answer"), else: gettext("Ask for a change")}
        </label>
        <textarea
          id={@id}
          name={@name}
          rows="2"
          maxlength="4000"
          dir="auto"
          disabled={@disabled}
          phx-debounce="300"
          placeholder={placeholder(@answers?, @workflow?)}
          data-testid="assistant-box"
          class="box-border block w-full resize-none border-none bg-transparent p-0 text-[12.5px] font-medium leading-[1.55] text-(--pb-text) outline-none focus:ring-0 placeholder:text-(--pb-text-hint) max-md:text-[16px]"
        >{"\n" <> @text}</textarea>
        <div class="mt-1.5 flex items-center gap-[7px]">
          <span
            data-testid={@about && "assistant-about"}
            class="flex min-w-0 flex-1 items-center gap-1.5 text-(--pb-text-muted)"
          >
            <span class="size-[5px] flex-none rounded-full bg-(--pb-focus-dot)" />
            <Talk.tag :if={@about} about={@about} />
            <button
              :if={@about && @tab}
              id="assistant-whole"
              type="button"
              phx-click={JS.push("whole", value: %{step: @about["step"]}, target: "#" <> @tab)}
              title={if @workflow?, do: gettext("The whole workflow"), else: gettext("All of it")}
              aria-label={
                if @workflow?, do: gettext("The whole workflow"), else: gettext("All of it")
              }
              class="grid size-5 flex-none place-items-center rounded-[6px] hover:bg-(--pb-focus-soft) hover:text-(--pb-focus) max-md:size-11"
            >
              <Panels.icon name={:close} size={11} />
            </button>
            <span :if={is_nil(@about)} class="truncate text-[11px] font-semibold">
              {if @workflow?, do: gettext("The whole workflow"), else: gettext("All of it")}
            </span>
          </span>
          <button
            type="submit"
            data-testid="assistant-send"
            class="inline-flex h-[30px] flex-none items-center gap-1.5 rounded-[9px] border-none bg-[linear-gradient(140deg,var(--pb-focus-from),var(--pb-focus))] px-3.5 text-[12px] font-bold text-(--pb-on-signal) hover:opacity-95 phx-submit-loading:opacity-60 max-md:h-11"
          >
            <Panels.icon name={:arrow_right} size={13} class="rtl:-scale-x-100" /> {gettext("Send")}
          </button>
        </div>
      </div>
    </div>
    """
  end

  defp starters do
    [
      gettext("Make it responsive"),
      gettext("Improve the contrast"),
      gettext("Add a contact section"),
      gettext("Make the text shorter")
    ]
  end

  defp fill(form, text, starter, target) do
    JS.push("validate",
      value: %{form => %{"text" => String.trim(String.trim(text) <> " " <> starter)}},
      target: target
    )
  end

  defp placeholder(true, _workflow?), do: gettext("Answer in your own words")

  defp placeholder(false, true),
    do: gettext("Describe a change, or ask it to build a whole workflow from one sentence")

  defp placeholder(false, false),
    do: gettext("Describe a change, such as \"add a testimonials section under the hero\"")

  @impl true
  def default_ui, do: %{type: :textarea}
end
