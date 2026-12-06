# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.RunLog do
  @moduledoc """
  The run log (#33): the latest run of the workflow in one line, `run {id} · {what it is doing}`,
  with "Open the run"; before the first run, "Try it in the sandbox", which starts the builder's
  Preview on the canvas (its `preview_toggle`), as the top bar's Preview does. The line carries
  its whole text as a title, so a narrow window that cuts it still tells it on hover.

  `bar/1` is the design's dark line at the foot of the canvas, in three states (no run, running,
  ended), read from the builder's overlay (`MishkaAutomationWeb.Builder.Live`), so it follows the
  run as it moves. `foot/1` draws it there: the workflow kind's `chrome footer`
  (`MishkaAutomationWeb.Builder.WorkflowKind`).
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Builder.Live
  alias MishkaAutomationWeb.Routes

  attr(:session, :map, required: true, doc: "the builder's session of the workflow")
  attr(:overlay, :map, default: %{}, doc: "the builder's overlay of the latest run")
  attr(:kind, :atom, default: nil)
  attr(:current_user, :any, default: nil)

  @doc "The run log line along the foot of the builder's canvas."
  def foot(assigns) do
    ~H"""
    <div class="bg-[#f6f5f2] px-3.5 pb-3 pt-2">
      <.bar overlay={@overlay} />
    </div>
    """
  end

  @doc "Which of the bar's three states the overlay is in: `:none`, `:running` or `:ended`."
  @spec state(map()) :: :none | :running | :ended
  def state(%{run: %{state: state}}) when state in [:held, :queued, :running, :waiting],
    do: :running

  def state(%{run: %{state: _ended}}), do: :ended
  def state(_overlay), do: :none

  attr(:id, :string, default: "automation-run-log-bar")
  attr(:overlay, :map, default: %{}, doc: "the builder's overlay of the latest run")

  @doc "The run log line: no run yet, a run going, or how the latest one ended, with its link."
  def bar(assigns) do
    run = assigns.overlay[:run]
    assigns = assign(assigns, state: state(assigns.overlay), run: run, text: text(run))

    ~H"""
    <div
      id={@id}
      data-testid="run-log-bar"
      data-state={@state}
      class="flex items-center gap-3 rounded-[12px] bg-[#17161a] px-4 py-2.5 font-['JetBrains_Mono',monospace] text-[12px] text-[#e8e6f0]"
    >
      <span class={[
        "size-2 flex-none rounded-full",
        @state == :running && "animate-pulse bg-[#8b86ff]",
        @state == :ended && "bg-[#1f9d6b]",
        @state == :none && "bg-[#6f6d68]"
      ]} />
      <span class="min-w-0 flex-1 truncate" title={@text} data-testid="run-log-line">
        {@text}
      </span>
      <a
        :if={@run}
        data-testid="run-log-open"
        href={Routes.run_path(@run.id)}
        class="flex-none font-sans text-[12px] font-bold text-[#bdb9ff]"
      >
        {gettext("Open the run")}
      </a>
      <button
        :if={is_nil(@run)}
        type="button"
        data-testid="run-log-try"
        phx-click="preview_toggle"
        class="flex-none font-sans text-[12px] font-bold text-[#bdb9ff]"
      >
        {gettext("Try it in the sandbox")}
      </button>
    </div>
    """
  end

  @doc ~s(The run log's words: "run 0193ab12 · It finished well", or the line before any run.)
  @spec text(map() | nil) :: String.t()
  def text(nil), do: gettext("no run yet · try it in the sandbox to see one here")

  def text(run),
    do: gettext("run %{id}", id: String.slice(run.id, 0, 8)) <> " · " <> Live.line(run)
end

defmodule MishkaAutomationWeb.Builder.RunLog.Level do
  @moduledoc """
  What the top bar's Level chip opens (#33): the workflow's autonomy level in a line
  (`MishkaAutomationWeb.Builder.Live.level_title/1`) and the way to its Trust tab on One workflow,
  where it is lowered and its history kept.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Builder.Live
  alias MishkaAutomationWeb.Routes

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} data-testid="builder-level" class="flex flex-col gap-3 p-5">
      <div class="flex items-center justify-between gap-3">
        <h2 class="m-0 text-[16px] font-semibold text-[#17161a]">
          {Live.level_title(%{session: @session})}
        </h2>
        <button
          type="button"
          phx-click="close_window"
          class="h-8 rounded-[9px] border border-[#ecebe6] px-3 text-[11.5px] font-bold"
        >
          {gettext("Close")}
        </button>
      </div>
      <p class="m-0 text-[12.5px] font-medium text-[#6f6d68]">
        {gettext(
          "The level says what a run may do alone. It is lowered on the Trust tab, which keeps why and who."
        )}
      </p>
      <a
        data-testid="builder-level-trust"
        href={Routes.workflow_path(@session.resource_id, "trust")}
        class="text-[12.5px] font-bold text-[#4f4bcc]"
      >
        {gettext("Open the Trust tab")}
      </a>
    </div>
    """
  end
end
