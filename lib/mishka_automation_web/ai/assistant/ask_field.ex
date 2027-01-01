# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Assistant.AskField do
  @moduledoc """
  The box of the Assistant tab (`MishkaAutomation.AI.Builder.AskAssistant`), a mishka_gervaz field
  type: starters that fill it, for a page or for a workflow, the box, what the message is about with the way
  to mean all of what is open, and Send. It is the answer box of a question the assistant asked back when
  the form's `defaults` say so (`answers?`); then it has no starters.

  A starter is written after what stands in the box, and the words stay the person's to change. The press
  sends the starter alone, through the form's own `validate`, and `started_with/2`, the form's `on_validate`
  hook, writes it after the text the server has then. The browser sends what was typed as the box is left,
  before the press, so nothing typed is lost. On a very low screen the starters go once there is a talk
  (`started?`), which needs the room.

  The box cuts nothing: near the longest message (`MishkaAutomation.AssistantMessage.longest/0`) it counts the
  letters, and over it says how many are too many, with all of the text still there.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AssistantMessage
  alias MishkaAutomationWeb.AI.Assistant.Talk
  alias MishkaAutomationWeb.FormState
  alias MishkaCmsBuilderWeb.Live.Panels
  alias Phoenix.LiveView.JS

  @behaviour MishkaGervaz.Form.Behaviours.FieldType
  @workflow MishkaAutomationWeb.Builder.WorkflowKind.key()

  # How many letters before the longest message the count shows, and what the browser takes at all.
  @near 400
  @pasted 40_000

  @impl true
  def render(assigns, _field) do
    defaults = assigns.state.defaults
    text = to_string(assigns.value || "")

    assigns =
      assign(assigns,
        text: text,
        room: room(text),
        pasted: @pasted,
        answers?: defaults[:answers?] == true,
        about: defaults[:about],
        tab: defaults[:tab],
        started?: defaults[:started?] == true,
        workflow?: match?(%{kind: @workflow}, defaults[:document])
      )

    ~H"""
    <div
      data-role="automation-own-label"
      class="flex min-w-0 flex-col gap-[9px] [@media(max-height:760px)]:gap-[7px]"
    >
      <div
        :if={not @answers?}
        id={@id <> "-starters"}
        phx-hook="PbDragScroll"
        role="group"
        aria-label={gettext("Starters")}
        class={[
          "flex cursor-grab select-none gap-[5px] overflow-x-auto [scrollbar-width:none] [&::-webkit-scrollbar]:hidden",
          @started? && "[@media(max-height:639px)_or_(max-width:767px)]:hidden"
        ]}
      >
        <button
          :for={starter <- starters(@workflow?)}
          type="button"
          phx-click={JS.push("validate", value: %{"starter" => starter}, target: @myself)}
          data-testid="assistant-chip"
          class="h-[26px] flex-none whitespace-nowrap rounded-[20px] border border-(--pb-border) bg-(--pb-subtle) px-2.5 text-[11px] font-semibold text-(--pb-text-3) hover:border-(--pb-focus-line) hover:text-(--pb-focus) max-md:h-11 max-md:px-4"
        >
          {starter}
        </button>
      </div>
      <div class="rounded-[13px] border border-(--pb-border) bg-(--pb-subtle) p-2.5 [@media(max-height:760px)]:p-2 focus-within:border-(--pb-focus-line-3) focus-within:bg-(--pb-float)">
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
          maxlength={@pasted}
          aria-describedby={@room && @id <> "-room"}
          dir="auto"
          disabled={@disabled}
          phx-debounce="300"
          placeholder={placeholder(@answers?, @workflow?)}
          data-testid="assistant-box"
          class="box-border block w-full resize-none border-none bg-transparent p-0 text-[12.5px] font-medium leading-[1.55] text-(--pb-text) outline-none focus:ring-0 placeholder:text-(--pb-text-hint) max-md:text-[16px]"
        >{"\n" <> @text}</textarea>
        <p
          :if={@room}
          id={@id <> "-room"}
          role="status"
          data-testid="assistant-room"
          class={[
            "mt-1 text-[11px] font-semibold",
            if(@room < 0, do: "text-(--pb-danger)", else: "text-(--pb-text-muted)")
          ]}
        >
          {said_room(@room)}
        </p>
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

  @doc """
  The form's `on_validate` hook: a pressed starter is written after what stands in the box, any other change
  passes as it is.
  """
  @spec started_with(map(), map()) :: map()
  def started_with(%{"starter" => "" <> starter} = params, %{form: %{name: name}} = state) do
    text = [FormState.value(state, :text, ""), starter] |> Enum.map_join(" ", &String.trim/1)

    params
    |> Map.delete("starter")
    |> Map.put(name, %{"text" => String.trim(text)})
  end

  def started_with(params, _state), do: params

  # The letters that still fit, nil while there is plenty.
  defp room(text) do
    case AssistantMessage.longest() - (text |> String.trim() |> String.length()) do
      left when left > @near -> nil
      left -> left
    end
  end

  defp said_room(left) when left < 0,
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{A message holds {$most :number} letters: {$count} is too many. Shorten it, nothing was cut.}}\n* {{A message holds {$most :number} letters: {$count} are too many. Shorten it, nothing was cut.}}",
        count: -left,
        most: AssistantMessage.longest()
      )

  defp said_room(left),
    do:
      gettext("{$used :number} of {$most :number} letters",
        used: AssistantMessage.longest() - left,
        most: AssistantMessage.longest()
      )

  defp starters(true) do
    [
      gettext("Explain this workflow"),
      gettext("Add an approval before it sends"),
      gettext("Tell me when it fails"),
      gettext("Try it in the sandbox")
    ]
  end

  defp starters(false) do
    [
      gettext("Make it responsive"),
      gettext("Improve the contrast"),
      gettext("Add a contact section"),
      gettext("Make the text shorter")
    ]
  end

  defp placeholder(true, _workflow?), do: gettext("Answer in your own words")

  defp placeholder(false, true),
    do: gettext("Describe a change, or ask it to build a whole workflow from one sentence")

  defp placeholder(false, false),
    do: gettext("Describe a change, such as \"add a testimonials section under the hero\"")

  @impl true
  def default_ui, do: %{type: :textarea}
end
