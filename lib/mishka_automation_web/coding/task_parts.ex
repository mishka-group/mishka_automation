# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.TaskParts do
  @moduledoc """
  What the pages Coding agents and Coding job draw of a task (#40, #70): `stages/1`, its six stages on
  one line, and `log/1`, lines of its log on a dark ground.

  ## Test ids

  `coding-stages`, `coding-stage` (with `data-step`), `coding-lines`, `coding-line`,
  `coding-line-now`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Coding.TaskWords
  alias MishkaAutomationWeb.Components

  @circles %{
    done: "border-[#1f9d6b] bg-[#1f9d6b] text-white",
    run: "mk-pulse-i border-[#5b57d6] bg-[#5b57d6] text-white",
    wait: "mk-pulse-a border-[#e0a23a] bg-[#e0a23a] text-white",
    fail: "border-[#c8546d] bg-[#c8546d] text-white",
    todo: "border-[#e4e2dc] bg-white text-[#6f6d68]"
  }

  attr(:task, :map, required: true)
  attr(:class, :any, default: nil)

  @doc "The six stages of `task`, done, now and to come."
  def stages(assigns) do
    stages = assigns.task |> TaskWords.stages() |> Enum.with_index(1)
    assigns = assign(assigns, stages: stages, circles: @circles, last: length(stages))

    ~H"""
    <ol
      class={["m-0 flex list-none items-start overflow-x-auto p-0", @class]}
      data-testid="coding-stages"
    >
      <li
        :for={{stage, number} <- @stages}
        class="flex min-w-[78px] flex-1 flex-col items-center gap-1.5"
        aria-current={stage.step in [:run, :wait, :fail] && "step"}
        data-testid="coding-stage"
        data-step={stage.step}
      >
        <span class="flex w-full items-center" aria-hidden="true">
          <span class={["h-0.5 flex-1", line(number > 1, stage.step != :todo)]}></span>
          <span class={[
            "flex h-7 w-7 flex-none items-center justify-center rounded-full border-2 text-[11px] font-extrabold",
            @circles[stage.step]
          ]}>
            <Components.glyph :if={stage.step == :done} name="check" size={13} />
            <span :if={stage.step != :done}>{number}</span>
          </span>
          <span class={["h-0.5 flex-1", line(number < @last, stage.step == :done)]}></span>
        </span>
        <span class={[
          "text-center text-[11px] font-bold",
          (stage.step == :todo && "text-[#6f6d68]") || "text-[#17161a]"
        ]}>
          {stage.name}
        </span>
        <span class="text-center text-[10px] font-medium text-[#6f6d68]">{stage.sub}</span>
      </li>
    </ol>
    """
  end

  defp line(false, _reached?), do: "bg-transparent"
  defp line(true, true), do: "bg-[#1f9d6b]"
  defp line(true, false), do: "bg-[#e4e2dc]"

  attr(:lines, :list, required: true)
  attr(:moving?, :boolean, default: false, doc: "the last line is what happens now")
  attr(:class, :any, default: nil)

  @doc "Lines of a log, the oldest first."
  def log(assigns) do
    ~H"""
    <Components.dark_block
      class={[
        "flex min-h-24 flex-col gap-1.5 px-4 pt-3 pb-3.5 text-[11px] leading-[1.5] text-white",
        Components.mono_font(),
        @class
      ]}
      data-testid="coding-lines"
    >
      <div
        :for={line <- @lines}
        id={"coding-line-#{line.id}"}
        class="mk-in flex gap-3"
        data-testid="coding-line"
      >
        <span class="w-[62px] flex-none text-[#a8a5a0]">{TaskWords.line_mark(line)}</span>
        <span class={["min-w-0 flex-1 [overflow-wrap:anywhere]", TaskWords.line_class(line)]}>
          {line.text}<span
            :if={@moving? and line == List.last(@lines)}
            class="text-[#a5a1ff] [animation:mk-caret_1s_steps(1)_infinite]"
            aria-hidden="true"
            data-testid="coding-line-now"
          > ▍</span>
        </span>
      </div>
    </Components.dark_block>
    """
  end
end
