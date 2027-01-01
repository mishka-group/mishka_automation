# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.FloorCard do
  @moduledoc """
  "The factory floor" (#40): one card for each coding task (`MishkaAutomation.Coding.Floor`), in six
  columns. The repository and "Mine" narrow it without a read, and a column shows three cards, then
  twenty more at each press.

  ## Test ids

  `coding-floor`, `coding-floor-repository`, `coding-floor-mine`, `coding-floor-column` (with
  `data-column`), `coding-floor-count`, `coding-task` (with `data-task` and `data-state`),
  `coding-floor-more`, `coding-floor-fewer`, `coding-floor-empty`, `coding-floor-all`,
  `coding-floor-loading`, `coding-floor-cut`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Floor
  alias MishkaAutomationWeb.Coding.TaskWords
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaCmsCore.Localized

  @first 3
  @step 20
  @top 3

  @doc "How many cards a column shows after one more press."
  @spec more(map(), String.t()) :: map()
  def more(shown, column), do: Map.update(shown, column, @first + @step, &(&1 + @step))

  @doc """
  The tasks of `floor` that `repository` (one, `"others"` for those past the first three, or nil)
  and `mine?` leave.
  """
  @spec kept(Floor.t(), String.t() | nil, boolean(), String.t()) :: [
          MishkaAutomation.CodingTask.t()
        ]
  def kept(%{tasks: tasks}, repository, mine?, user_id) do
    top = top(tasks)

    Enum.filter(tasks, fn task ->
      in_repository?(task.repository, repository, top) and (not mine? or mine?(task, user_id))
    end)
  end

  defp in_repository?(_name, nil, _top), do: true
  defp in_repository?(name, "others", top), do: name not in top
  defp in_repository?(name, repository, _top), do: name == repository

  defp mine?(%{made_by_id: id}, id), do: true
  defp mine?(%{machine: %{owner_id: id}}, id), do: true
  defp mine?(_task, _user_id), do: false

  defp top(tasks) do
    tasks
    |> Enum.frequencies_by(& &1.repository)
    |> Map.delete(nil)
    |> Enum.sort_by(fn {name, count} -> {-count, name} end)
    |> Enum.take(@top)
    |> Enum.map(&elem(&1, 0))
  end

  @doc "The ids of the tasks that came to `floor` since it was read as `before`; none the first time."
  @spec fresh(map() | nil, map()) :: [String.t()]
  def fresh(nil, _floor), do: []

  def fresh(before, floor) do
    known = MapSet.new(before.tasks, & &1.id)
    for %{id: id} <- floor.tasks, not MapSet.member?(known, id), do: id
  end

  attr(:floor, :map, required: true, doc: "nil while it is read")
  attr(:repository, :string, default: nil)
  attr(:mine?, :boolean, default: false)
  attr(:shown, :map, required: true, doc: "how many cards each opened column shows")
  attr(:fresh, :list, default: [], doc: "the ids `fresh/2` answers")
  attr(:user, :map, required: true)

  @doc "The card."
  def card(assigns) do
    assigns = assign(assigns, :kept, assigns.floor && kept(assigns))

    ~H"""
    <Components.card
      title={gettext("The factory floor")}
      sub={
        gettext(
          "One card is one task on its own branch. A card moves right only when the step before it left proof. Press a card to open the task."
        )
      }
      testid="coding-floor"
    >
      <:tools>
        <div :if={@floor} class="flex flex-wrap items-center gap-2 max-[640px]:w-full">
          <Components.segmented
            :if={@floor.tasks != []}
            options={repositories(@floor.tasks)}
            value={@repository || "all"}
            event="floor_repository"
            label={gettext("Which repository")}
            testid="coding-floor-repository"
          />
          <button
            type="button"
            phx-click="floor_mine"
            aria-pressed={to_string(@mine?)}
            class={[
              "inline-flex h-9 cursor-pointer items-center gap-1.5 rounded-[10px] border px-3 text-[12.5px] font-bold max-[640px]:h-11",
              (@mine? && "border-[#c3c1f0] bg-[#f2f1fc] text-[#4f4bcc]") ||
                "border-[#ecebe6] bg-white text-[#3a382f]"
            ]}
            data-testid="coding-floor-mine"
          >
            <Components.glyph name="filter" size={13} />{gettext("Mine")}
          </button>
        </div>
      </:tools>

      <div class="grid grid-cols-6 items-start gap-2.5 max-[1180px]:grid-cols-3 max-[640px]:grid-cols-1">
        <.column
          :for={column <- TaskWords.columns()}
          name={column}
          tasks={@kept && Enum.filter(@kept, &(TaskWords.column(&1) == column))}
          shown={Map.get(@shown, to_string(column), 3)}
          asks={(@floor && @floor.asks) || []}
          moving={@floor && moving(@floor.now)}
          fresh={@fresh}
          sites?={is_nil(@user.site_id)}
        />
      </div>

      <p
        :if={@floor && @floor.more?}
        class="mt-3 mb-0 text-[11.5px] font-medium text-[#6f6d68]"
        data-testid="coding-floor-cut"
      >
        {gettext("The newest {$count} tasks are shown.", count: Floor.most())}
      </p>

      <div
        :if={@kept == [] and @floor.tasks != []}
        class="flex flex-col items-center gap-1 px-5 py-[22px] text-center"
        data-testid="coding-floor-empty"
      >
        <div class="text-[13.5px] font-bold text-[#17161a]">
          {gettext("No task fits this filter")}
        </div>
        <div class="text-[12.5px] font-medium text-[#6f6d68]">
          {(@mine? && gettext("Nothing of yours is on the floor in these repositories.")) ||
            gettext("Nothing of this repository is on the floor.")}
        </div>
        <Components.action_button
          class="mt-1.5"
          phx-click="floor_all"
          data-testid="coding-floor-all"
        >
          {gettext("Show every task")}
        </Components.action_button>
      </div>
    </Components.card>
    """
  end

  defp kept(%{floor: floor, repository: repository, mine?: mine?, user: user}),
    do: kept(floor, repository, mine?, user.id)

  # The task whose agent called last, which the card of who works now opens on.
  defp moving([%{id: id} | _]), do: id
  defp moving([]), do: nil

  defp repositories(tasks) do
    top = top(tasks)
    others? = Enum.any?(tasks, &(&1.repository not in top))

    [%{value: "all", label: gettext("All repositories")}] ++
      Enum.map(top, &%{value: &1, label: TaskWords.short(&1)}) ++
      if(others?, do: [%{value: "others", label: gettext("Others")}], else: [])
  end

  @tops %{
    ready: "border-t-[#cfcdc6]",
    claimed: "border-t-[#8b87ea]",
    working: "border-t-[#5b57d6]",
    checks: "border-t-[#e0a23a]",
    person: "border-t-[#c8546d]",
    ended: "border-t-[#1f9d6b]"
  }

  attr(:name, :atom, required: true)
  attr(:tasks, :any, required: true)
  attr(:shown, :integer, required: true)
  attr(:asks, :list, required: true)
  attr(:moving, :string, required: true)
  attr(:fresh, :list, required: true)
  attr(:sites?, :boolean, required: true)

  defp column(assigns) do
    count = length(assigns.tasks || [])

    assigns =
      assign(assigns,
        top: @tops[assigns.name],
        count: count,
        rest: max(count - assigns.shown, 0),
        opened?: assigns.shown > @first and count > @first
      )

    ~H"""
    <div
      class={["min-w-0 rounded-[14px] border-t-[3px] bg-[#f3f2ed] p-[9px]", @top]}
      data-testid="coding-floor-column"
      data-column={@name}
    >
      <div class="flex items-center justify-between px-1 pt-0.5 pb-2">
        <h3 class="m-0 text-[12px] font-bold text-[#17161a]">{TaskWords.column_name(@name)}</h3>
        <span
          :if={@tasks}
          class={["text-[11px] font-semibold text-[#6f6d68]", Components.mono_font()]}
          data-testid="coding-floor-count"
        >
          {Localized.number(@count)}
        </span>
      </div>
      <div
        :if={is_nil(@tasks)}
        class="flex flex-col gap-[7px]"
        aria-busy="true"
        data-testid="coding-floor-loading"
      >
        <span :for={_ <- 1..2} class="mk-skel block h-[76px] rounded-[11px]"></span>
      </div>
      <div :if={@tasks} class="flex flex-col gap-[7px]">
        <.task
          :for={task <- Enum.take(@tasks, @shown)}
          task={task}
          mine?={Enum.any?(@asks, &(&1.mine? and &1.task.id == task.id))}
          moving?={task.id == @moving}
          fresh?={task.id in @fresh}
          site?={@sites?}
        />
        <div
          :if={@tasks == []}
          class="rounded-[11px] border border-dashed border-[#d6d3cb] px-2 py-3.5 text-center text-[11px] font-medium text-[#6f6d68]"
        >
          {gettext("Nothing here")}
        </div>
        <button
          :if={@rest > 0}
          type="button"
          phx-click="floor_more"
          phx-value-column={@name}
          class="min-h-6 cursor-pointer border-0 bg-transparent text-center text-[11px] font-bold text-[#4f4bcc]"
          data-testid="coding-floor-more"
        >
          {gettext("+ {$count} more", count: @rest)}
        </button>
        <button
          :if={@opened?}
          type="button"
          phx-click="floor_fewer"
          phx-value-column={@name}
          class="min-h-6 cursor-pointer border-0 bg-transparent text-center text-[11px] font-bold text-[#4f4bcc]"
          data-testid="coding-floor-fewer"
        >
          {gettext("Show fewer")}
        </button>
      </div>
    </div>
    """
  end

  attr(:task, :map, required: true)
  attr(:mine?, :boolean, required: true)
  attr(:moving?, :boolean, required: true)
  attr(:fresh?, :boolean, required: true)
  attr(:site?, :boolean, required: true)

  defp task(assigns) do
    {icon, tone} = TaskWords.mark(assigns.task)

    assigns =
      assign(assigns, icon: icon, tone: MishkaAutomationWeb.Design.tone(tone))

    ~H"""
    <.link
      navigate={Routes.coding_job_path(@task.id)}
      class={[
        "mk-card block rounded-[11px] border bg-white p-2.5 text-[#1b1a18] no-underline",
        edge(@mine?, @moving?),
        @fresh? && "mk-new"
      ]}
      data-testid="coding-task"
      data-task={@task.id}
      data-state={@task.state}
    >
      <span class={["block truncate text-[10px] text-[#6f6d68]", Components.mono_font()]}>
        {TaskWords.about(@task)}
      </span>
      <span class="mt-1 block text-[12px] font-bold leading-[1.35] text-[#17161a] [overflow-wrap:anywhere]">
        {@task.title}
      </span>
      <Components.site_label :if={@site?} name={@task.site.name} class="mt-1" />
      <span class="mt-2 flex items-center gap-1.5">
        <span class={[
          "flex h-5 w-5 flex-none items-center justify-center rounded-md",
          @tone.bg,
          @tone.fg
        ]}>
          <Components.glyph name={@icon} size={11} />
        </span>
        <span class={[
          "min-w-0 truncate text-[10.5px] font-semibold",
          who_class(@task.state)
        ]}>
          {TaskWords.who(@task, @mine?)}
        </span>
      </span>
      <span class="mt-2 block">
        <Components.step_bar steps={TaskWords.steps(@task)} testid="coding-task-steps" />
      </span>
    </.link>
    """
  end

  defp edge(true, _moving?), do: "border-[#e0a23a] shadow-[0_0_0_3px_rgba(224,162,58,0.18)]"
  defp edge(false, true), do: "border-[#8b87ea] shadow-[0_0_0_3px_rgba(109,105,230,0.14)]"
  defp edge(false, false), do: "border-[#ecebe6] shadow-[0_1px_2px_rgba(30,28,24,0.04)]"

  defp who_class(:failed), do: "text-[#a23a52]"
  defp who_class(:waiting), do: "text-[#8a5a00]"
  defp who_class(_state), do: "text-[#5c5a54]"
end
