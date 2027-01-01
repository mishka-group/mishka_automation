# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Agents.Job do
  @moduledoc """
  One task of a coding agent (#70, design board Task) at
  `/admin/dashboard/automation/agents/jobs/:id?tab=&file=`: its state, what happens now and what a
  person can do about it (`MishkaAutomationWeb.Coding.JobHead`), its six stages, and the tabs of
  `automation.agents.job` (`MishkaAutomation.Hooks.JobPage`). A site admin opens their site's tasks, a
  master those of any site by the address.

  Whoever holds `automation:agents:write` gives, frees, stops, takes over and restarts it, writes to its
  agent and runs the checks again (`MishkaAutomationWeb.Coding.JobPress`). Who made the task answers
  what its agent asks too.

  Live: it follows the site's tasks and their checks, and reads again once a minute, since an agent that
  stops calling says nothing. `MishkaAutomation.Coding.Job` reads what the open tab shows, and the change
  of a file never comes with a message.

  ## Test ids

  `automation-agent-job-page`, `agent-job-not-here`, `agents-off`, `job-pill`, `job-agent`, `job-level`;
  the head's in `MishkaAutomationWeb.Coding.JobHead`, the windows' in
  `MishkaAutomationWeb.Coding.JobPress`, the tabs' in `MishkaAutomationWeb.Coding.JobTabs`,
  `MishkaAutomationWeb.Coding.ChangesTab` and `MishkaAutomationWeb.Coding.ChecksTab`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.agents.job")}}
  )

  on_mount({MishkaAutomationWeb.RecordSite, :task})
  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{Coding, CodingTask, Topics}
  alias MishkaAutomation.Coding.{Checks, Job}
  alias MishkaAutomation.Coding.Tasks.JobForm
  alias MishkaAutomationWeb.Checks.Taught
  alias MishkaAutomationWeb.Coding.{ChecksTab, ChecksWords, JobHead, JobPress, JobTabs, JobWords}
  alias MishkaAutomationWeb.Coding.{Pairing, Parts, TaskParts, TaskWords}
  alias MishkaAutomationWeb.{Components, Live, RecordSite, Routes, UIAdapter}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, RecordPage, Windows}
  alias MishkaGervaz.Toast

  @page MishkaAutomation.Events.job_page()
  # The presses after which the page shows something else; the others open a window or ask first.
  @changing ~w(job_push_again job_more job_stopped job_freed job_taken ask_approve ask_refused)

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    user = AccessPermissions.with_permissions(socket.assigns.current_user)

    new_socket =
      socket
      |> assign(page_title: gettext("Task"), current_user: user, at: Helpers.uuid(id))
      |> assign(on?: Coding.on?(user.site_id), may_write?: Pairing.may_write?(user))
      |> assign(tab: nil, file: 0, diff: nil, place?: true, check: nil, taught: [])
      |> JobPress.attach()
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round, inline: [JobTabs.form()])
      |> Leave.attach(params: ["tab"])
      |> Toast.attach()
      |> load()
      |> Parts.look_again()
      |> Live.tables(&Topics.coding/1, &fresh/1, halt: false)

    {:ok, new_socket}
  end

  defp load(%{assigns: %{on?: true, at: id, current_user: user}} = socket) when is_binary(id) do
    case CodingTask.of(id, user, Job.loads()) do
      {:ok, task} -> found(socket, task)
      {:error, _gone} -> missing(socket)
    end
  end

  defp load(socket), do: missing(socket)

  defp missing(socket),
    do: assign(socket, task: nil, may_run?: false, round: nil, job: nil, tabs: [], context: %{})

  defp found(%{assigns: %{current_user: user}} = socket, task) do
    context = %{actor: user, site_id: task.site_id, record: task}

    assign(socket,
      task: task,
      may_run?: socket.assigns.may_write? and WorkflowParts.may?(task, user, :runner),
      round: Checks.last(task, user),
      page_title: task.title,
      context: context,
      tabs: PageParts.all(@page, :tab, context)
    )
  end

  @impl true
  def handle_params(params, _uri, socket) do
    new_socket =
      socket
      |> assign(tab: RecordPage.tab(socket.assigns.tabs, params), file: at(params["file"]))
      |> tab_read()

    {:noreply, new_socket}
  end

  defp at(file) when is_binary(file) do
    case Integer.parse(file) do
      {at, ""} when at in 0..999 -> at
      _other -> 0
    end
  end

  defp at(_none), do: 0

  defp fresh(socket), do: socket |> load() |> tab_read()

  # What only one tab shows is read for that tab alone.
  defp tab_read(%{assigns: %{task: %{} = task, tab: tab} = assigns} = socket) do
    job = Job.read(task, tab && tab.key, assigns.current_user, assigns.most)
    socket |> assign(:job, job) |> tab_own()
  end

  defp tab_read(socket), do: socket

  defp tab_own(%{assigns: %{tab: %{key: "changes"}} = assigns} = socket) do
    files = (assigns.round && assigns.round.files) || []
    file = if Enum.at(files, assigns.file), do: assigns.file, else: 0

    diff =
      with %{"path" => path} <- Enum.at(files, file),
           do: Checks.diff(assigns.round, path, assigns.current_user)

    assign(socket, file: file, diff: diff)
  end

  defp tab_own(%{assigns: %{task: task, tab: %{key: "checks"}}} = socket),
    do:
      assign(socket,
        diff: nil,
        place?: Checks.place(task.site_id) != nil,
        taught: taught(task, socket.assigns.current_user)
      )

  defp tab_own(socket), do: assign(socket, :diff, nil)

  # What its repairs led to, once the lesson writer looked at it.
  defp taught(%{taught_at: nil}, _user), do: []
  defp taught(%{id: id}, user), do: Taught.read(%{task_id: id}, user)

  ## Presses

  @impl true
  def handle_event("job_check_open", %{"key" => key}, %{assigns: %{task: %{}}} = socket)
      when is_binary(key),
      do:
        {:noreply, socket |> assign(:check, key) |> Windows.open(ChecksTab.drawer_id(), :drawer)}

  def handle_event(
        "job_checks_again",
        _params,
        %{assigns: %{task: %{} = task, may_run?: true}} = socket
      ) do
    new_socket =
      case Checks.run_again(task, socket.assigns.current_user) do
        {:ok, round} ->
          text = gettext("The {$count} server checks run again.", count: length(round.wanted))
          socket |> fresh() |> Toast.push(:info, text)

        {:error, sentence} ->
          Toast.push(socket, :warn, sentence)
      end

    {:noreply, new_socket}
  end

  def handle_event(event, params, %{assigns: %{task: %{}}} = socket) do
    new_socket = JobPress.press(event, params, socket) || socket
    {:noreply, if(event in @changing, do: fresh(new_socket), else: new_socket)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{} = message, %{assigns: %{task: %{}}} = socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &fresh/1)}

  def handle_info(:coding_look_again, socket),
    do: {:noreply, socket |> fresh() |> Parts.look_again()}

  def handle_info({:toast_undo, undo}, %{assigns: %{task: %{}}} = socket),
    do: {:noreply, fresh(JobPress.undo(undo, socket) || socket)}

  def handle_info({:form_saved, :create, %JobForm{} = form}, socket),
    do: {:noreply, socket |> JobPress.saved(form) |> fresh()}

  def handle_info({:form_cancelled, JobForm}, socket), do: {:noreply, JobPress.cancelled(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  ## The page

  @impl true
  def render(%{task: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-agent-job-page">
      <Parts.off :if={!@on?} />
      <RecordPage.not_here
        :if={@on?}
        title={gettext("This task is not here")}
        text={
          RecordSite.why(
            @current_user,
            gettext("It may have been removed, or the address may be wrong.")
          )
        }
        back={gettext("Back to Coding agents")}
        navigate={Routes.agents_path()}
        testid="agent-job-not-here"
      />
    </div>
    """
  end

  def render(assigns) do
    path = Routes.coding_job_path(assigns.task.id)
    tab = (assigns.tab && %{"tab" => assigns.tab.key}) || %{}
    row = Enum.find(ChecksWords.rows(assigns.task, assigns.round), &(&1.key == assigns.check))

    request = Enum.find(requests(assigns.job), &(&1.id == assigns.request))

    assigns =
      assigns
      |> assign(check_row: row, asked: request)
      |> assign(:tab_links, RecordPage.tab_links(assigns.tabs, assigns.task, path, tab))
      |> assign(
        :part_context,
        Map.merge(
          assigns.context,
          Map.take(assigns, [
            :may_write?,
            :may_run?,
            :round,
            :diff,
            :file,
            :place?,
            :taught,
            :job,
            :say_round
          ])
        )
      )

    ~H"""
    <div
      class={["flex flex-col gap-4", Components.design_text()]}
      data-testid="automation-agent-job-page"
    >
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <RecordPage.frame
        title={@task.title}
        trail={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("Coding agents"), navigate: Routes.agents_path()},
          %{label: TaskWords.crumb(@task)}
        ]}
        title_class={Components.serif_font()}
        testid="job"
      >
        <:pill>
          <Components.pill entry={TaskWords.state(@task)} testid="job-pill" />
          <Components.chip testid="job-agent">{JobWords.agent(@task)}</Components.chip>
          <Components.chip testid="job-level">
            {gettext("Level {$level}", level: @task.level)}
          </Components.chip>
          <Components.site_label :if={is_nil(@current_user.site_id)} name={@task.site.name} />
        </:pill>
        <:sub>
          {TaskWords.meta(@task)}. {TaskWords.passes(@task)}
        </:sub>
        <:actions>
          <Parts.back testid="job-back" />
          <JobHead.actions task={@task} ask={@job.ask} may_write?={@may_write?} may_run?={@may_run?} />
        </:actions>

        <JobHead.banner
          task={@task}
          ask={@job.ask}
          lines={@job.lines}
          round={@round}
          push={@job.push}
          pusher={@job.pusher}
          held={@job.held}
          may_write?={@may_write?}
          may_run?={@may_run?}
        />
        <section class="rounded-2xl border border-[#ecebe6] bg-white px-5 py-4">
          <TaskParts.stages task={@task} />
        </section>
        <RecordPage.tabs
          tabs={@tab_links}
          tab={@tab && @tab.key}
          guard={Windows.inline_dirty?(assigns)}
        />
        <PageParts.part
          :if={@tab}
          part={@tab}
          id={"job-tab-" <> @tab.key}
          record={@task}
          context={@part_context}
        />
      </RecordPage.frame>

      <ChecksTab.drawer row={@check_row} task={@task} round={@round} />
      <JobPress.window
        part={@part}
        starts={@form_starts}
        round={@form_round}
        task={@task}
        user={@current_user}
      />
      <JobPress.drawer
        request={@asked}
        card_id={@asked && @job.cards[@asked.id]}
        task={@task}
      />
      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp requests(%{requests: requests}), do: requests
  defp requests(nil), do: []
end
