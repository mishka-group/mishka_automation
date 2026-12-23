# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Run.Answer do
  @moduledoc """
  One run's Answer tab (#313), an `automation.run` part (`MishkaAutomation.AI.Hooks.RunPage`): what
  the Answer from notes step the record shows (`ai.answer`) wrote, each sentence with the numbers
  of its sources, and under it the sources. A number opens its note, so a person sees whether the
  note says it. A step with no answer says why.

  It reads nothing: the step's output holds the answer and where each note is. Whether the person
  may open the note is the note's own page to say.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Answer
  alias MishkaAutomationWeb.{Components, Run}

  @type_key "ai.answer"

  @doc "Whether One run of `context` shows the tab: its run has an Answer from notes step."
  @spec shown?(map()) :: boolean()
  def shown?(%{record: run}), do: run |> Run.Page.steps() |> Enum.any?(&(&1["type"] == @type_key))
  def shown?(_context), do: false

  attr(:part, :any, default: nil)
  attr(:record, :map, required: true)
  attr(:context, :map, default: %{})

  @doc "The answer of the step the record shows, with its sources (see the moduledoc)."
  def answer(assigns) do
    output = output(assigns.record.step)

    assigns =
      assign(assigns,
        sentences: List.wrap(output["sentences"]),
        cited: List.wrap(output["cited"]),
        removed: output["removed"] || 0,
        none: none(assigns.record.step, output)
      )

    ~H"""
    <div data-testid="run-answer">
      <p
        :if={@none}
        class="m-0 text-[12.5px] font-medium text-[#6f6d68]"
        data-testid="run-answer-none"
      >
        {@none}
      </p>
      <p
        :if={@sentences != []}
        class="m-0 text-[13.5px] font-medium leading-6 text-[#17161a] [overflow-wrap:anywhere]"
        data-testid="run-answer-text"
      >
        <span :for={sentence <- @sentences} data-testid="run-answer-sentence">
          {sentence["text"]}
          <.place
            :for={source <- sources(sentence, @cited)}
            source={source}
            class="ms-0.5 inline-flex min-w-[20px] items-center justify-center rounded-md bg-[#eeedfd] px-1 text-[11px] font-bold leading-[18px] text-[#4f4bcc] no-underline hover:bg-[#e4e2ff]"
            title={Answer.named(source)}
            testid="run-answer-number"
          >
            {source["n"]}
          </.place>
        </span>
      </p>
      <ol
        :if={@cited != []}
        class="m-0 mt-3.5 flex list-none flex-col gap-1.5 p-0"
        aria-label={gettext("The notes it answers from")}
      >
        <li
          :for={source <- @cited}
          class="flex flex-wrap items-center gap-x-2.5 gap-y-1 rounded-xl border border-[#f0efea] bg-[#faf9f6] px-3 py-2"
          data-testid="run-answer-source"
        >
          <span class={["text-[11px] font-bold text-[#6f6d68]", Components.mono_font()]}>
            [{source["n"]}]
          </span>
          <.place
            source={source}
            class="min-w-0 flex-[1_1_200px] break-words text-[12.5px] font-bold text-[#4f4bcc] no-underline hover:underline"
            testid="run-answer-note"
          >
            {Answer.named(source)}
          </.place>
          <a
            :if={web?(source["from"])}
            href={source["from"]}
            target="_blank"
            rel="noopener noreferrer nofollow"
            class="min-w-0 max-w-full truncate text-[11.5px] font-medium text-[#6f6d68]"
            data-testid="run-answer-from"
          >
            {source["from"]}
          </a>
        </li>
      </ol>
      <p
        :if={@removed > 0 and @sentences != []}
        class="m-0 mt-2.5 text-[12px] font-semibold text-[#8a5a00]"
        data-testid="run-answer-removed"
      >
        {gettext(
          ".input {$count :number}\n.match $count\none {{One thing the model wrote named no real source, so it was taken out.}}\n* {{{$count} things the model wrote named no real source, so they were taken out.}}",
          count: @removed
        )}
      </p>
    </div>
    """
  end

  attr(:source, :map, required: true)
  attr(:class, :string, required: true)
  attr(:title, :string, default: nil)
  attr(:testid, :string, required: true)
  slot(:inner_block, required: true)

  # Where a source opens: a note's page here, a record's own page in a tab of its own, or its words
  # alone when it has no address.
  defp place(%{source: %{"note_id" => id, "address" => "/" <> _path}} = assigns)
       when is_binary(id) do
    ~H"""
    <.link
      navigate={@source["address"]}
      class={@class}
      title={@title}
      data-testid={@testid}
      phx-no-format
    >{render_slot(@inner_block)}</.link>
    """
  end

  defp place(assigns) do
    ~H"""
    <a
      :if={opens?(@source["address"])}
      href={@source["address"]}
      target="_blank"
      rel="noopener noreferrer"
      class={@class}
      title={@title}
      data-testid={@testid}
      phx-no-format
    >{render_slot(@inner_block)}</a>
    <span :if={not opens?(@source["address"])} class={@class} title={@title} data-testid={@testid}>
      {render_slot(@inner_block)}
    </span>
    """
  end

  defp opens?("//" <> _host), do: false
  defp opens?("/" <> _path), do: true
  defp opens?(address), do: web?(address)

  defp web?("https://" <> _rest), do: true
  defp web?("http://" <> _rest), do: true
  defp web?(_address), do: false

  defp sources(%{"sources" => numbers}, cited), do: Enum.filter(cited, &(&1["n"] in numbers))
  defp sources(_sentence, _cited), do: []

  defp none(%{type: @type_key}, %{"sentences" => [_one | _more]}), do: nil
  defp none(%{type: @type_key}, %{"why" => "" <> why}), do: why
  # A sandbox's written-down answer has no sentence of its own.
  defp none(%{type: @type_key}, %{"answer" => "" <> answer}), do: answer

  defp none(%{type: @type_key}, _output),
    do: gettext("No answer yet. It shows here once it is written.")

  defp none(_step, _output),
    do: gettext("This step answers no question. An answer shows on an Answer from notes step.")

  defp output(%{step_run: %{output: %{} = output}}), do: output
  defp output(_step), do: %{}
end
