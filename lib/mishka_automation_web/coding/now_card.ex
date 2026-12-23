# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.NowCard do
  @moduledoc """
  "Working now" (#40): the tasks whose agents work at this moment, at most four, one shown with its
  stages and the last lines of its log (`MishkaAutomation.Coding.Floor`).

  ## Test ids

  `coding-now`, `coding-now-pick`, `coding-now-task` (with `data-task`), `coding-now-state`,
  `coding-now-open`, `coding-now-none`, `coding-now-loading`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Coding.{TaskParts, TaskWords}
  alias MishkaAutomationWeb.{Components, Routes}

  attr(:floor, :map, required: true, doc: "nil while it is read")
  attr(:picked, :string, default: nil, doc: "the id of the task a person picked")

  @doc "The card."
  def card(assigns) do
    now = (assigns.floor && assigns.floor.now) || []
    assigns = assign(assigns, now: now, task: picked(now, assigns.picked))

    ~H"""
    <Components.card
      title={gettext("Working now")}
      sub={gettext("The sessions that are open on the runner and on paired machines.")}
      body_class="p-0"
      class="overflow-hidden"
      testid="coding-now"
    >
      <:tools>
        <Components.segmented
          :if={length(@now) > 1}
          options={Enum.map(@now, &%{value: &1.id, label: TaskWords.about(&1)})}
          value={@task.id}
          event="now_pick"
          param="id"
          label={gettext("Which session")}
          testid="coding-now-pick"
        />
      </:tools>

      <div :if={is_nil(@floor)} class="p-5" aria-busy="true" data-testid="coding-now-loading">
        <div class="mk-skel h-[180px] rounded-xl"></div>
      </div>

      <div :if={@task} data-testid="coding-now-task" data-task={@task.id}>
        <div class="flex flex-wrap items-center gap-3 px-5 py-3.5">
          <span class="flex h-11 w-11 flex-none items-center justify-center rounded-xl bg-[linear-gradient(140deg,#7b77ee,#4f4bcc)] text-white">
            <Components.glyph name="git" size={20} />
          </span>
          <div class="min-w-0 flex-[1_1_260px]">
            <div class={[
              "text-[17px] font-semibold text-[#17161a] [overflow-wrap:anywhere]",
              Components.space_font()
            ]}>
              {@task.title}
            </div>
            <div class={[
              "mt-0.5 text-[11px] text-[#6f6d68] [overflow-wrap:anywhere]",
              Components.mono_font()
            ]}>
              {TaskWords.meta(@task)}
            </div>
          </div>
          <Components.pill entry={TaskWords.state(@task)} testid="coding-now-state" />
          <Components.chip>{TaskWords.worker(@task)}</Components.chip>
          <Components.action_button
            navigate={Routes.coding_job_path(@task.id)}
            data-testid="coding-now-open"
          >
            {gettext("Open the task")}
          </Components.action_button>
        </div>
        <TaskParts.stages task={@task} class="px-5 pt-1 pb-4" />
        <TaskParts.log lines={@floor.lines[@task.id] || []} moving?={TaskWords.moving?(@task)} />
      </div>

      <Components.list_state
        :if={@floor && is_nil(@task)}
        status={:empty}
        title={gettext("No agent is working right now")}
        text={gettext("A session shows here as soon as an agent claims a task.")}
        testid="coding-now-none"
      />
    </Components.card>
    """
  end

  defp picked(now, id), do: Enum.find(now, List.first(now), &(&1.id == id))
end
