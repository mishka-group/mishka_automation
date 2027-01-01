# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Tabs.Overview do
  @moduledoc """
  The Overview tab of One workflow (#56): on the left the lane of its steps, each with its state
  in the newest run (a step opens its drawer on the page), its activity and its latest runs; on the
  right its facts (with its budget this month and who answers its cards), what it uses and its
  proof. A phone shows one half at a time, the right one for `?view=facts`
  (`MishkaAutomationWeb.Workflow.Parts.tabs/1`). A part of `automation.workflow`'s `:tab` slot (`MishkaAutomation.Hooks.WorkflowPage`).

  Its tools, skills and models are read from its steps, a "Use a CMS tool" step naming the Library tool it calls and an AI step the
  skills it may load and the model that answers it.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  @blocks %{"activity" => :activity, "latest" => :latest, "budget" => :budget}

  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomation.Spend.Words, as: SpendWords
  alias MishkaAutomationWeb.{Components, Design, PersonLink, Routes}
  alias MishkaAutomationWeb.Run.Words
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Workflow.{Page, Proof, StepChecks, Uses}
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.{PageParts, Panel}

  @impl true
  def update(%{heard: %{topic: "automation:eval_" <> _rest}}, socket),
    do: {:ok, read(socket, :proof)}

  def update(%{heard: _message}, socket), do: {:ok, socket}
  def update(%{changed: true}, socket), do: {:ok, read_all(socket)}
  def update(%{retry: key}, socket), do: {:ok, read(socket, Map.get(@blocks, key))}

  def update(assigns, socket) do
    workflow = assigns.record
    lane = Page.lane(workflow)
    reads = knowledge_reads(socket, workflow, assigns.context.actor)
    models = models(socket, workflow, lane)

    new_socket =
      socket
      |> assign(workflow: workflow, lane: lane, runs: Page.lane_runs(workflow))
      |> assign(:context, assigns.context)
      |> assign(:knowledge_reads, {workflow.updated_at, reads})
      |> assign(:models, {workflow.updated_at, models})
      |> assign(
        uses: Uses.uses(lane, reads, models, workflow.site_id),
        check_count: StepChecks.count(workflow)
      )
      |> answerers(workflow)
      |> assign(
        facts: PageParts.all(MishkaAutomation.Events.workflow_page(), :fact, assigns.context),
        panels: PageParts.all(MishkaAutomation.Events.workflow_page(), :panel, assigns.context)
      )
      |> read_once()

    {:ok, new_socket}
  end

  # The memories it reads are read once per change of the workflow, as who answers its cards is.
  defp knowledge_reads(
         %{assigns: %{knowledge_reads: {updated_at, items}}},
         %{updated_at: updated_at},
         _actor
       ),
       do: items

  defp knowledge_reads(_socket, workflow, actor), do: Page.knowledge_reads(workflow, actor)

  # As are the models its AI steps ask.
  defp models(%{assigns: %{models: {updated_at, items}}}, %{updated_at: updated_at}, _lane),
    do: items

  defp models(_socket, workflow, lane), do: Page.ai_models(lane, workflow.site_id)

  # Who answers its cards is read once per draft: the page hands the tab a new workflow on every
  # change, and the draft names the same people until it is saved again.
  defp answerers(%{assigns: %{answerers: {updated_at, _names}}} = socket, %{
         updated_at: updated_at
       }),
       do: socket

  defp answerers(socket, workflow),
    do:
      assign(
        socket,
        :answerers,
        {workflow.updated_at, Page.answerers(workflow, socket.assigns.context.actor)}
      )

  # A block reads when the tab opens, and again when the page hands it a "Try again" or a change.
  defp read_once(%{assigns: %{activity: _read}} = socket), do: socket
  defp read_once(socket), do: read_all(socket)

  defp read_all(socket),
    do: socket |> read(:activity) |> read(:latest) |> read(:budget) |> read(:proof)

  @doc false
  def read(socket, :activity) do
    %{id: id, site_id: site} = socket.assigns.workflow
    actor = socket.assigns.context.actor

    MishkaGervaz.Messages.assign_async(socket, :activity, fn ->
      answer(:activity, Page.activity(id, site, actor))
    end)
  end

  def read(socket, :latest) do
    %{id: id, site_id: site} = socket.assigns.workflow
    actor = socket.assigns.context.actor

    MishkaGervaz.Messages.assign_async(socket, :latest, fn ->
      answer(:latest, Page.latest_runs(id, site, actor, 5))
    end)
  end

  def read(socket, :budget) do
    workflow = socket.assigns.workflow
    actor = socket.assigns.context.actor

    MishkaGervaz.Messages.assign_async(socket, :budget, fn ->
      answer(:budget, SpendPage.workflow_month(workflow, actor))
    end)
  end

  def read(socket, :proof) do
    workflow = socket.assigns.workflow
    actor = socket.assigns.context.actor

    MishkaGervaz.Messages.assign_async(socket, :proof, fn ->
      answer(:proof, {:ok, Proof.suite(workflow, actor)})
    end)
  end

  def read(socket, _unknown), do: socket

  # Which run the lane shows, when there is more than one to show: the newest and each run that has
  # not ended, one press away, and the way to the rest of those on the Runs page.
  attr(:runs, :map, required: true)
  attr(:workflow, :map, required: true)

  defp lane_runs(assigns) do
    ~H"""
    <div
      :if={length(@runs.choices) > 1 or @runs.more > 0}
      class="mt-3 flex flex-wrap items-center gap-1.5"
      data-testid="lane-runs"
    >
      <span class="mr-1 text-[11.5px] font-semibold text-[#6f6d68]">{gettext("Showing")}</span>
      <.link
        :for={run <- @runs.choices}
        patch={Routes.workflow_path(@workflow.id, "overview") <> "&run=" <> run.id}
        replace
        aria-current={run.shown? && "true"}
        class={[
          "inline-flex items-center gap-1.5 whitespace-nowrap rounded-full border px-2.5 py-[3px] text-[11.5px] font-bold no-underline",
          run.shown? && "border-[#4f4bcc] bg-[#efeefc] text-[#3f3bb8]",
          !run.shown? && "border-[#e6e4de] bg-white text-[#3a382f]"
        ]}
        data-testid={"lane-run-#{run.id}"}
      >
        <span class={["h-1.5 w-1.5 rounded-full", Design.run_state(run.state).dot]}></span>
        {run.number}
        <span class="font-medium text-[#6f6d68]">
          {(run.newest? && gettext("newest")) || Words.state(run.state)}
        </span>
      </.link>
      <.link
        :if={@runs.more > 0}
        navigate={Routes.runs_path(workflow: @workflow.id, state: "running")}
        class="text-[11.5px] font-extrabold text-[#4f4bcc] no-underline"
        data-testid="lane-runs-more"
      >
        {gettext(".input {$count :number}\n.match $count\n* {{{$count} more not ended}}",
          count: @runs.more
        )}
      </.link>
    </div>
    """
  end

  # Which half a phone shows; a wider screen shows both.
  defp facts?(context), do: context[:view] == "facts"

  defp answer(key, {:ok, value}), do: {:ok, %{key => value}}
  defp answer(_key, {:error, reason}), do: {:error, reason}

  @impl true
  def render(assigns) do
    ~H"""
    <div
      class="grid grid-cols-1 items-start gap-4 lg:grid-cols-[minmax(0,1.55fr)_minmax(0,1fr)]"
      data-testid="workflow-overview"
    >
      <div class={["flex min-w-0 flex-col gap-4", facts?(@context) && "max-[640px]:hidden"]}>
        <section class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]">
          <div class="flex flex-wrap items-center justify-between gap-2.5">
            <div>
              <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
                {gettext("The lane")}
              </h2>
              <div class="mt-[3px] text-xs font-medium text-[#6f6d68]">
                {gettext(
                  ".input {$count :number}\n.match $count\none {{{$count} step. Press a step to see what it does and how it did.}}\n* {{{$count} steps. Press a step to see what it does and how it did.}}",
                  count: Page.step_count(@lane)
                )}
              </div>
            </div>
            <.link
              :if={is_nil(WorkflowParts.rests(@workflow))}
              href={Routes.builder_path(@workflow.id)}
              class="max-[640px]:hidden whitespace-nowrap text-xs font-extrabold text-[#4f4bcc] no-underline"
              data-testid="lane-builder"
            >
              {gettext("Open in the builder")}
            </.link>
            <span
              :if={why = WorkflowParts.rests(@workflow)}
              title={why}
              class="max-[640px]:hidden cursor-not-allowed whitespace-nowrap text-xs font-extrabold text-[#6f6d68]"
              data-testid="lane-builder"
            >
              {gettext("Open in the builder")}
            </span>
          </div>
          <.lane_runs runs={@runs} workflow={@workflow} />
          <div class="mt-4" data-testid="workflow-lane">
            <button
              :for={{step, index} <- Enum.with_index(@lane)}
              type="button"
              phx-click="open_step"
              phx-value-step={step.id}
              class="mk-row flex w-full cursor-pointer gap-[13px] rounded-xl border-0 bg-transparent px-2 text-left text-[#1b1a18]"
              data-testid={"lane-step-#{step.id}"}
              data-state={step.state}
            >
              <span class="flex flex-col items-center pt-2">
                <span class={[
                  "box-border flex h-7 w-7 flex-none items-center justify-center rounded-full border-2 text-[11.5px] font-extrabold transition-colors",
                  stop_class(step.state)
                ]}>
                  <Components.glyph :if={step.state == :done} name="check" size={13} stroke="2.4" />
                  <span :if={step.state != :done and step.number}>{step.number}</span>
                  <Components.glyph
                    :if={step.state != :done and is_nil(step.number)}
                    name={Design.step_kind(step.kind).icon}
                    size={13}
                  />
                </span>
                <span class={[
                  "mt-[3px] -mb-[5px] min-h-2.5 w-0.5 flex-auto",
                  index == length(@lane) - 1 && "bg-transparent",
                  index < length(@lane) - 1 && step.state == :done && "bg-[#1f9d6b]",
                  index < length(@lane) - 1 && step.state != :done && "bg-[#e6e4de]"
                ]}></span>
              </span>
              <span class="min-w-0 flex-auto pt-2 pb-3">
                <span class="flex flex-wrap items-center gap-2">
                  <span class="text-[13.5px] font-bold text-[#17161a]">{step.name}</span>
                  <span class={[
                    "inline-flex items-center whitespace-nowrap rounded-[7px] px-[7px] py-px text-[10.5px] font-semibold",
                    Design.step_kind(step.kind).bg,
                    Design.step_kind(step.kind).fg
                  ]}>
                    {Design.step_kind(step.kind).label}
                  </span>
                  <span :if={step.note} class="text-[11.5px] font-medium text-[#6f6d68]">
                    {step.note}
                  </span>
                  <Components.chip :if={step.round} testid={"lane-round-#{step.id}"}>
                    {gettext("round {$n}", n: step.round)}
                  </Components.chip>
                  <Components.chip :if={step.try} testid={"lane-try-#{step.id}"}>
                    {gettext("try {$n}", n: step.try)}
                  </Components.chip>
                  <Components.chip :if={step.branches} testid={"lane-branches-#{step.id}"}>
                    {step.branches}
                  </Components.chip>
                  <span class="flex-auto"></span>
                  <span class={["whitespace-nowrap text-[11.5px] font-bold", word_class(step.state)]}>
                    {Page.lane_word(step)}
                  </span>
                </span>
                <span
                  :if={step.state == :run}
                  class="mt-[7px] block h-1 overflow-hidden rounded-[3px] bg-[#e4e2f7]"
                >
                  <span class="mk-stripes block h-full w-1/2 rounded-[3px] bg-[#6d69e6]"></span>
                </span>
              </span>
            </button>
            <Components.list_state
              :if={@lane == []}
              status={:empty}
              title={gettext("No step yet")}
              text={gettext("Add its steps in the builder.")}
            />
          </div>
        </section>

        <section class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]">
          <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Activity")}
          </h2>
          <div
            class="mt-[3px] flex flex-wrap items-center gap-x-3 gap-y-1 text-xs font-medium text-[#6f6d68]"
            data-testid="activity-legend"
          >
            <span>{gettext("Runs each day, last 14 days.")}</span>
            <span class="inline-flex items-center gap-1.5" data-testid="activity-legend-failed">
              <span
                class="size-2.5 rounded-[3px] bg-[#c8546d]"
                aria-hidden="true"
                data-testid="activity-legend-swatch"
              ></span>
              {gettext("Failed runs")}
            </span>
          </div>
          <Panel.panel :let={activity} async={@activity} key={:activity}>
            <div
              class="mt-3.5 grid grid-cols-2 gap-2.5 xl:grid-cols-4"
              data-testid="workflow-activity"
            >
              <.tile
                label={gettext("Runs today")}
                value={@workflow.runs_today || 0}
                note={gettext("{$n} in all", n: @workflow.live_run_count || 0)}
                testid="activity-today"
              />
              <.tile
                label={gettext("Finished well")}
                value={Page.share(@workflow.recent)}
                note={gettext("of the last 20")}
                testid="activity-well"
              />
              <.tile
                label={gettext("Usual time")}
                value={Page.ms(@workflow.recent["usual_ms"])}
                note={
                  gettext("slowest of 20: {$time}", time: Page.ms(@workflow.recent["slowest_ms"]))
                }
                testid="activity-time"
              />
              <.tile
                label={gettext("Cost a run")}
                value={WorkflowParts.cost(@workflow)}
                title={WorkflowParts.cost_title(@workflow)}
                note={
                  gettext(
                    ".input {$count :number}\n.match $count\none {{asked a person once}}\n* {{asked a person {$count} times}}",
                    count: @workflow.recent["asked"] || 0
                  )
                }
                testid="activity-cost"
              />
            </div>
            <div
              class="mt-3.5 flex h-[84px] items-end gap-[5px] border-b border-[#ecebe6]"
              data-testid="activity-days"
            >
              <span
                :for={{day, index} <- Enum.with_index(activity)}
                class="flex h-full flex-[1_1_0] flex-col-reverse gap-px"
                title={
                  gettext("{$day}: {$runs} runs, {$failed} failed",
                    day: day["day"],
                    runs: day["runs"],
                    failed: day["failed"]
                  )
                }
                data-testid="activity-day"
                data-runs={day["runs"]}
                data-failed={day["failed"]}
              >
                <span
                  class={[
                    "rounded-t-[3px]",
                    index == 13 && "bg-[#6d69e6]",
                    index != 13 && "bg-[#8fcfab]"
                  ]}
                  style={"height: #{Page.bar(day["runs"] - day["failed"], activity)}%"}
                ></span>
                <span
                  class="rounded-t-[3px] bg-[#c8546d]"
                  style={"height: #{Page.bar(day["failed"], activity)}%"}
                  data-testid="activity-failed"
                ></span>
              </span>
            </div>
            <div class={[
              "mt-[5px] flex justify-between text-[10px] text-[#6f6d68]",
              Components.mono_font()
            ]}>
              <span>{Page.day_label(List.first(activity))}</span>
              <span>{Page.day_label(Enum.at(activity, 6))}</span>
              <span>{gettext("today")}</span>
            </div>
          </Panel.panel>
        </section>

        <section class="overflow-hidden rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]">
          <div class="flex items-center justify-between gap-2.5 px-5 pt-4 pb-3">
            <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("Latest runs")}
            </h2>
            <.link
              patch={Routes.workflow_path(@workflow.id, "runs")}
              class="whitespace-nowrap text-xs font-extrabold text-[#4f4bcc] no-underline"
              data-testid="latest-all"
            >
              {gettext("All its runs")}
            </.link>
          </div>
          <Panel.panel :let={runs} async={@latest} key={:latest} class="px-0">
            <.link
              :for={run <- runs}
              navigate={Routes.run_path(run.id)}
              class="mk-row grid grid-cols-[86px_minmax(0,1.2fr)_minmax(0,1fr)_90px_84px] items-center gap-3 border-t border-[#f0efea] px-5 py-2.5 text-inherit no-underline"
              data-testid="latest-run"
            >
              <span class={["text-[11px] font-semibold text-[#17161a]", Components.mono_font()]}>
                {Words.number(run)}
              </span>
              <span><Components.run_pill
                state={run.shown_state}
                sandbox={run.sandbox}
                asked={run.asked}
              /></span>
              <span class="truncate text-xs font-medium text-[#6f6d68]">{Words.started_by(run)}</span>
              <span class="text-xs font-medium text-[#6f6d68]">{WorkflowParts.ago(run.inserted_at)}</span>
              <span class={["text-right text-[11px] text-[#5c5a54]", Components.mono_font()]}>
                {Words.duration(run)}
              </span>
            </.link>
            <div
              :if={runs == []}
              class="flex flex-col items-center gap-1.5 border-t border-[#f0efea] px-5 py-7 text-center"
              data-testid="latest-none"
            >
              <div class="text-[13.5px] font-bold text-[#17161a]">{gettext("No run yet")}</div>
              <div class="text-xs font-medium text-[#6f6d68]">
                {gettext(
                  "It has never started. Try it once in the sandbox: real input, and outside actions are only written down unless a step is set to run for real."
                )}
              </div>
              <Components.action_button
                why={WorkflowParts.rests(@workflow)}
                phx-click="try"
                data-testid="latest-try"
              >
                {gettext("Try it in the sandbox")}
              </Components.action_button>
            </div>
          </Panel.panel>
        </section>
      </div>

      <div
        class={["flex min-w-0 flex-col gap-4", !facts?(@context) && "max-[640px]:hidden"]}
        data-testid="overview-facts"
      >
        <section
          class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
          data-testid="workflow-facts"
        >
          <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Facts")}
          </h2>
          <dl class="m-0 mt-3 flex flex-col">
            <.fact label={gettext("Owner")} testid="fact-owner">
              <PersonLink.name
                :if={@workflow.owner_id}
                id={@workflow.owner_id}
                name={WorkflowParts.owner_name(@workflow)}
                viewer={@context.actor}
                class="flex items-center gap-2 text-[#17161a]"
                data-testid="fact-owner-link"
              >
                <Components.avatar
                  name={WorkflowParts.owner_name(@workflow)}
                  class={WorkflowParts.avatar_class(WorkflowParts.owner_name(@workflow))}
                />
                {WorkflowParts.owner_name(@workflow)}
              </PersonLink.name>
              <span :if={is_nil(@workflow.owner_id)}>{WorkflowParts.owner_name(@workflow)}</span>
            </.fact>
            <.fact label={gettext("Project")} testid="fact-project">{@workflow.project.name}</.fact>
            <.fact label={gettext("Site")} testid="fact-site">{site_name(@workflow)}</.fact>
            <.fact label={gettext("Starts")} testid="fact-starts">
              {WorkflowParts.starts(@workflow)}
            </.fact>
            <.fact label={gettext("Version")} testid="fact-version">
              {Page.version_fact(@workflow)}
            </.fact>
            <.fact label={gettext("Level")} testid="fact-level">
              <.link
                patch={Routes.workflow_path(@workflow.id, "trust")}
                class="flex items-center gap-[7px] text-[12.5px] font-bold text-[#4f4bcc] no-underline"
              >
                <span class="flex gap-0.5">
                  <span
                    :for={level <- 1..4}
                    class={[
                      "h-3.5 w-[9px] rounded-[2px]",
                      level <= @workflow.level && "bg-[#6d69e6]",
                      level > @workflow.level && "bg-[#e4e2dc]"
                    ]}
                  ></span>
                </span>
                {Design.level(@workflow.level).rule}
              </.link>
            </.fact>
            <Panel.panel
              :let={budget}
              async={@budget}
              key={:budget}
              rows={1}
              error={gettext("Its budget could not be read.")}
              class="border-t border-[#f0efea] py-[9px]"
            >
              <div data-testid="fact-budget">
                <div class="flex items-baseline justify-between gap-2.5">
                  <span class="text-xs font-medium text-[#6f6d68]">
                    {budget_label(budget.period)}
                  </span>
                  <span class={["text-[11px] font-semibold text-[#17161a]", Components.mono_font()]}>
                    {budget_text(budget)}
                  </span>
                </div>
                <div class="mt-[7px] h-1.5 overflow-hidden rounded bg-[#eceae4]">
                  <div
                    class={[
                      "h-full rounded",
                      (budget.pct >= 90 && "bg-[#e0a23a]") || "bg-[#5b57d6]"
                    ]}
                    style={"width: #{budget.pct}%"}
                  >
                  </div>
                </div>
              </div>
            </Panel.panel>
            <.fact label={gettext("Answers its cards")} testid="fact-answers">
              <span
                :if={elem(@answerers, 1) != []}
                class="flex justify-end pl-[5px]"
                title={Page.answers(@workflow)}
              >
                <PersonLink.name
                  :for={person <- elem(@answerers, 1)}
                  id={person.id}
                  name={person.name}
                  viewer={@context.actor}
                  class="-ml-[5px] rounded-full"
                  data-testid="fact-answerer"
                >
                  <Components.avatar
                    name={person.name}
                    class={["border-2 border-white", WorkflowParts.avatar_class(person.name)]}
                  />
                </PersonLink.name>
              </span>
              <span :if={elem(@answerers, 1) == []}>{Page.answers(@workflow)}</span>
            </.fact>
            <PageParts.part
              :for={part <- @facts}
              part={part}
              id={"workflow-fact-" <> part.key}
              record={@workflow}
              context={@context}
            />
          </dl>
        </section>

        <section
          class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
          data-testid="workflow-uses"
        >
          <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("What it uses")}
          </h2>
          <div class="mt-[3px] text-xs font-medium text-[#6f6d68]">
            {gettext("Press one to open it.")}
          </div>
          <div :for={group <- @uses} class="mt-3" data-testid={"uses-#{group.key}"}>
            <div class="text-[10.5px] font-bold text-[#6f6d68]">{group.label}</div>
            <div class="mt-1.5 flex flex-wrap gap-1.5">
              <.use_chip :for={item <- group.items} item={item} mono={group.mono?} />
              <span :if={group.items == []} class="text-xs font-medium text-[#6f6d68]">
                {group.none}
              </span>
            </div>
          </div>
        </section>

        <section
          class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
          data-testid="workflow-proof"
        >
          <div class="flex items-center justify-between gap-2.5">
            <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("Proof")}
            </h2>
            <.link
              patch={Routes.workflow_path(@workflow.id, "checks")}
              class="whitespace-nowrap text-xs font-extrabold text-[#4f4bcc] no-underline"
              data-testid="proof-checks"
            >
              {gettext("Checks and evals")}
            </.link>
          </div>
          <div class="mt-3 grid grid-cols-2 gap-2">
            <div
              class={["rounded-xl px-3 py-2.5", suite_class(@proof).bg]}
              data-testid="proof-evals"
            >
              <div class={["text-[10.5px] font-bold", suite_class(@proof).fg]}>
                {gettext("Eval cases")}
              </div>
              <div class={[
                "mt-[3px] text-[19px] font-semibold tracking-[-0.02em] text-[#17161a]",
                Components.space_font()
              ]}>
                {if(@proof.ok?, do: Proof.short(@proof.result), else: "…")}
              </div>
            </div>
            <div class="rounded-xl bg-[#f2f1fc] px-3 py-2.5" data-testid="proof-step-checks">
              <div class="text-[10.5px] font-bold text-[#4f4bcc]">
                {gettext("Checks on steps")}
              </div>
              <div class={[
                "mt-[3px] text-[19px] font-semibold tracking-[-0.02em] text-[#17161a]",
                Components.space_font()
              ]}>
                {if(@check_count == 0, do: gettext("None"), else: @check_count)}
              </div>
            </div>
          </div>
        </section>
        <PageParts.part
          :for={part <- @panels}
          part={part}
          id={"workflow-panel-" <> part.key}
          record={@workflow}
          context={@context}
        />
      </div>
    </div>
    """
  end

  attr(:item, :map, required: true)
  attr(:mono, :boolean, default: false)

  defp use_chip(%{item: %{href: href}} = assigns) when is_binary(href) do
    ~H"""
    <.link
      navigate={@item.href}
      class={[
        "mk-b2 inline-flex items-center whitespace-nowrap rounded-[7px] border border-[#ecebe6] bg-[#faf9f6] px-2 py-[3px] text-[11px] font-semibold text-[#3a382f] no-underline",
        @mono && Components.mono_font()
      ]}
      data-testid="uses-chip"
    >
      {@item.label}
    </.link>
    """
  end

  defp use_chip(assigns) do
    ~H"""
    <span
      class={[
        "inline-flex items-center whitespace-nowrap rounded-[7px] border border-[#ecebe6] bg-[#faf9f6] px-2 py-[3px] text-[11px] font-semibold text-[#3a382f]",
        @mono && Components.mono_font()
      ]}
      data-testid="uses-chip"
    >
      {@item.label}
    </span>
    """
  end

  attr(:label, :string, required: true)
  attr(:value, :any, required: true)
  attr(:note, :string, default: nil)
  attr(:title, :string, default: nil)
  attr(:testid, :string, default: nil)

  defp tile(assigns) do
    ~H"""
    <div
      class="rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5"
      title={@title}
      data-testid={@testid}
    >
      <div class="text-[10.5px] font-bold text-[#6f6d68]">{@label}</div>
      <div class={[
        "mt-[3px] text-[19px] font-semibold tracking-[-0.02em] text-[#17161a]",
        Components.space_font()
      ]}>
        {(is_integer(@value) && Localized.number(@value)) || @value}
      </div>
      <div :if={@note} class="mt-px text-[11px] font-medium text-[#6f6d68]">{@note}</div>
    </div>
    """
  end

  attr(:label, :string, required: true)
  attr(:testid, :string, default: nil)
  slot(:inner_block, required: true)

  defp fact(assigns) do
    ~H"""
    <div
      class="flex items-center justify-between gap-3.5 border-t border-[#f0efea] py-[9px] first:border-t-0"
      data-testid={@testid}
    >
      <dt class="flex-none text-xs font-medium text-[#6f6d68]">{@label}</dt>
      <dd class="m-0 min-w-0 text-right text-[12.5px] font-bold text-[#17161a]">
        {render_slot(@inner_block)}
      </dd>
    </div>
    """
  end

  defp budget_label(:day), do: gettext("Budget today")
  defp budget_label(:month), do: gettext("Budget this month")

  defp budget_text(%{spent: spent, unpriced_calls: unpriced, cap: nil}),
    do: gettext("{$used}, no budget set", used: SpendWords.cost(spent, unpriced))

  defp budget_text(%{spent: spent, unpriced_calls: unpriced, cap: cap}),
    do: SpendWords.of(spent, unpriced, SpendPage.money(cap))

  defp suite_class(%{result: suite}) do
    case Proof.tone(suite) do
      :ok -> %{bg: "bg-[#edf7f1]", fg: "text-[#177a53]"}
      :mute -> %{bg: "bg-[#f2f1ec]", fg: "text-[#5c5a54]"}
      _under -> %{bg: "bg-[#fbeef1]", fg: "text-[#a23a52]"}
    end
  end

  defp site_name(%{site: %{name: name}}) when is_binary(name), do: name
  defp site_name(_workflow), do: "—"

  defp stop_class(:done), do: "border-[#1f9d6b] bg-[#1f9d6b] text-white"
  defp stop_class(:run), do: "mk-pulse-i border-[#6d69e6] bg-[#6d69e6] text-white"
  defp stop_class(:wait), do: "mk-pulse-a border-[#e0a23a] bg-[#e0a23a] text-white"
  defp stop_class(:fail), do: "border-[#c8546d] bg-[#c8546d] text-white"
  defp stop_class(:warned), do: "border-[#e0a23a] bg-[#e0a23a] text-white"
  defp stop_class(:kept), do: "border-[#a8a5a0] bg-[#f2f1ec] text-[#5c5a54]"
  defp stop_class(:stopped), do: "border-[#a8a5a0] bg-[#a8a5a0] text-white"
  defp stop_class(_todo), do: "border-[#dcdad3] bg-white text-[#8a877f]"

  defp word_class(:done), do: "text-[#177a53]"
  defp word_class(:run), do: "text-[#4f4bcc]"
  defp word_class(state) when state in [:wait, :warned], do: "text-[#8a5a00]"
  defp word_class(:fail), do: "text-[#a23a52]"
  defp word_class(:kept), do: "text-[#5c5a54]"
  defp word_class(:stopped), do: "text-[#5c5a54]"
  defp word_class(_todo), do: "text-[#8a877f]"
end
