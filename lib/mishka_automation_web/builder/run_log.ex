# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.RunLog do
  @moduledoc """
  The run log (#33): the latest run of the workflow in one line, `run {id} · {what it is doing}`,
  with "Open the run"; before the first run, "Try it in the sandbox", to the workflow's page
  where its Try it starts one. Opened by the toolbar's live link (a `{:drawer, module}` of
  `MishkaAutomationWeb.Builder.WorkflowKind`); it reads the builder's overlay
  (`MishkaAutomationWeb.Builder.Live`), so it follows the run as it moves.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Builder.Live
  alias Phoenix.LiveView.JS

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :run, assigns.overlay[:run])

    ~H"""
    <div id={@id} data-testid="run-log" class="flex flex-col gap-3 p-5">
      <div class="flex items-center justify-between">
        <h2 class="m-0 text-[16px] font-semibold text-[#17161a]">{gettext("Run log")}</h2>
        <button
          type="button"
          phx-click={JS.push("close_window")}
          class="h-8 rounded-[9px] border border-[#ecebe6] px-3 text-[11.5px] font-bold"
        >
          {gettext("Close")}
        </button>
      </div>
      <div class="rounded-[12px] bg-[#17161a] px-4 py-3 font-['JetBrains_Mono',monospace] text-[12px] text-[#e8e6f0]">
        <span :if={@run} data-testid="run-log-line">
          {gettext("run %{id}", id: String.slice(@run.id, 0, 8))} · {Live.link_label(%{
            overlay: @overlay
          })}
        </span>
        <span :if={is_nil(@run)} data-testid="run-log-line">
          {gettext("no run yet · try it in the sandbox to see one here")}
        </span>
      </div>
      <a
        :if={is_nil(@run)}
        data-testid="run-log-try"
        href={MishkaAutomationWeb.Routes.workflow_path(@session.resource_id)}
        class="text-[12.5px] font-bold text-[#4f4bcc]"
      >
        {gettext("Try it in the sandbox")}
      </a>
      <a
        :if={@run}
        href={MishkaAutomationWeb.Routes.run_path(@run.id)}
        class="text-[12.5px] font-bold text-[#4f4bcc]"
      >
        {gettext("Open the run")}
      </a>
    </div>
    """
  end
end
