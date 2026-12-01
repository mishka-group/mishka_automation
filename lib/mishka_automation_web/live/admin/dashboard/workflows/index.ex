# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Workflows.Index do
  @moduledoc """
  The Workflows page (#28) at `/admin/dashboard/automation/workflows`: every workflow of the site,
  or of every site for a master on All sites, as lanes or a board, the archived ones apart, with
  the filters, the bulk actions and the two forms of #28.

  The page is thin. The list is `MishkaAutomation.Workflow`'s gervaz table (its templates draw
  the design); the page owns the address, in #28's own parameters (`q`, `project`, `owner`,
  `level`, `trigger`, `state`, `view`, `scope`, `page`, `per`), which every control of the list
  changes and the table reads back (`MishkaCmsCoreWeb.Live.Admin.UrlNames`). It asks before it
  acts (`MishkaCmsCoreWeb.Live.Admin.Ask`, with a reason where #28 asks why), opens the forms in
  windows (`MishkaCmsCoreWeb.Live.Admin.Windows`) and says what happened in toasts with Undo
  (`MishkaGervaz.Toast`). The rows follow their workflows and runs live through the table's own
  realtime (`MishkaGervaz.Table.Realtime`).

  What the filter row offers (the projects with their counts, and the people who may make
  workflows) is read once, after the page connects.

  ## Telemetry

    * `[:mishka_cms, :automation_bulk]` when a bulk action of the page has run, with the
      measurements `:picked` (the workflows the selection named) and `:done` (the ones it changed or
      started), and the metadata `:kind` (`"run_now"`, `"pause"`, `"resume"`, `"lower_level"`,
      `"move"` or `"archive"`) and `:user_id`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.workflows")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  require Ash.Query

  alias MishkaAutomation.{Project, ProjectMember, Run, Workflow}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.UIAdapter
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, UrlNames, Windows}
  alias MishkaGervaz.Toast
  alias MishkaGervaz.UIAdapters.Tailwind
  alias Phoenix.LiveView.JS

  @path "/admin/dashboard/automation/workflows"
  @table "workflows-table"
  @new_window "new-workflow-window"
  @run_window "run-window"
  @bulk_window "bulk-window"
  @params ~w(q project owner level trigger state view scope page per)
  @filters ~w(q project owner level trigger state)
  @names [
    prefix: "wf",
    filters: [:q, :project, :owner, :level, :trigger, :state, :scope],
    template: {"view", %{"lanes" => :workflow_lanes, "board" => :workflow_board}},
    page: "page",
    page_size: "per",
    defaults: %{"scope" => "active"}
  ]

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(:page_title, gettext("Workflows"))
      |> assign(:params, %{})
      |> assign(:url_state, nil)
      |> assign(:form_round, 0)
      |> assign(:new_step, nil)
      |> assign(:run_workflow, nil)
      |> assign(:picked, nil)
      |> assign(:bulk_error, nil)
      |> assign(:choices, %{projects: [], sites: [], counts: %{}, people: []})
      |> assign(:new_site, nil)
      |> Windows.attach(start_over: :form_round, outside: ["workflows-search"])
      |> Toast.attach()
      |> MishkaGervaz.Table.Realtime.attach()
      |> load_choices()

    {:ok, new_socket}
  end

  @impl true
  def handle_params(params, uri, socket) do
    own = Map.take(params, @params)
    url_state = UrlNames.decode(own, uri, Workflow, @names)

    new_socket =
      socket
      |> assign(:params, own)
      |> assign(:url_state, url_state)

    {:noreply, new_socket}
  end

  ## The address

  @impl true
  def handle_event("search", %{"q" => q}, socket), do: {:noreply, search(socket, q)}
  def handle_event("search", %{"value" => q}, socket), do: {:noreply, search(socket, q)}

  def handle_event("filter", %{"_target" => [name]} = params, socket) when name in @filters,
    do: {:noreply, patch(socket, %{name => params[name]})}

  def handle_event("filter", _params, socket), do: {:noreply, socket}

  def handle_event("view", %{"view" => view}, socket) when view in ["lanes", "board"],
    do: {:noreply, patch(socket, %{"view" => view, "scope" => nil})}

  def handle_event("scope", %{"scope" => scope}, socket) when scope in ["active", "archived"],
    do: {:noreply, patch(socket, %{"scope" => scope})}

  def handle_event("chip", %{"state" => state}, socket) do
    picked = if socket.assigns.params["state"] == state, do: nil, else: state
    {:noreply, patch(socket, %{"state" => picked, "view" => "lanes"})}
  end

  def handle_event("more", %{"state" => state}, socket),
    do: {:noreply, patch(socket, %{"state" => state, "view" => "lanes", "scope" => nil})}

  def handle_event("clear", _params, socket),
    do: {:noreply, patch(socket, Map.new(@filters, &{&1, nil}))}

  def handle_event("per", %{"per" => per}, socket) when per in ["20", "50"],
    do: {:noreply, patch(socket, %{"per" => per})}

  def handle_event("page", %{"page" => page}, socket),
    do: {:noreply, patch(socket, %{"page" => page}, false)}

  ## One workflow

  def handle_event("do_pause", %{"id" => id, "reason" => reason}, socket) do
    with_workflow(socket, id, fn workflow ->
      case MishkaAutomation.pause_workflow(
             workflow,
             %{reason: blank(reason)},
             opts(socket, workflow)
           ) do
        {:ok, paused} ->
          toast(socket, :ok, gettext("\"%{name}\" is paused.", name: paused.name),
            undo: {:resume, [paused.id]}
          )

        {:error, error} ->
          refused(socket, error)
      end
    end)
  end

  def handle_event("do_archive", %{"id" => id, "reason" => reason}, socket) do
    with_workflow(socket, id, fn workflow ->
      case MishkaAutomation.archive_workflow(workflow, %{reason: reason}, opts(socket, workflow)) do
        {:ok, archived} ->
          toast(socket, :ok, gettext("\"%{name}\" was archived.", name: archived.name),
            undo: {:unarchive, [archived.id]}
          )

        {:error, error} ->
          refused(socket, error)
      end
    end)
  end

  def handle_event("restore", %{"id" => id}, socket) do
    with_workflow(socket, id, fn workflow ->
      case MishkaAutomation.unarchive_workflow(workflow, opts(socket, workflow)) do
        {:ok, back} ->
          text = gettext("\"%{name}\" is back in the list, paused.", name: back.name)
          toast(socket, :ok, text)

        {:error, error} ->
          refused(socket, error)
      end
    end)
  end

  ## Many workflows

  def handle_event("do_bulk", %{"kind" => kind} = params, socket) do
    case socket.assigns.picked do
      %{kind: picked_kind, workflows: workflows} when picked_kind == kind ->
        new_socket =
          socket
          |> assign(:picked, nil)
          |> bulk(kind, workflows, params)
          |> unpick()

        {:noreply, new_socket}

      _gone ->
        {:noreply, socket}
    end
  end

  def handle_event("bulk_form", %{"kind" => kind} = params, socket) do
    case bulk_form_error(kind, params) do
      nil ->
        new_socket = socket |> Windows.close(@bulk_window) |> assign(:bulk_error, nil)
        handle_event("do_bulk", params, new_socket)

      error ->
        {:noreply, assign(socket, :bulk_error, error)}
    end
  end

  def handle_event("new_site", %{"site" => site_id}, socket) do
    new_socket =
      socket
      |> assign(:new_site, site_id)
      |> update(:form_round, &(&1 + 1))

    {:noreply, new_socket}
  end

  def handle_event("bulk_cancel", _params, socket),
    do: {:noreply, socket |> Windows.close(@bulk_window) |> assign(:picked, nil)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  ## What the table and the forms say

  @impl true
  def handle_info({:row_action, "run_now", %{"id" => id}}, socket) do
    with_workflow(socket, id, fn workflow ->
      socket
      |> assign(:run_workflow, workflow)
      |> update(:form_round, &(&1 + 1))
      |> Windows.open(@run_window)
    end)
  end

  def handle_info({:row_action, "pause", %{"id" => id}}, socket) do
    with_workflow(socket, id, fn workflow ->
      confirm = [
        title: gettext("Pause \"%{name}\"?", name: workflow.name),
        body:
          gettext(
            "New runs will not start. A run that is going now finishes. Its triggers stay as they are, and you can turn it on again at any time."
          ),
        tone: :warn,
        confirm_label: gettext("Pause it"),
        reason: [
          label: gettext("Why (shown to the others)"),
          placeholder: gettext("The site is being redesigned"),
          required: false
        ]
      ]

      Ask.ask(socket, confirm, workflow, "do_pause", %{"id" => workflow.id})
    end)
  end

  def handle_info({:row_action, "resume", %{"id" => id}}, socket) do
    with_workflow(socket, id, fn workflow ->
      case MishkaAutomation.resume_workflow(workflow, opts(socket, workflow)) do
        {:ok, on} -> toast(socket, :ok, gettext("\"%{name}\" is on again.", name: on.name))
        {:error, error} -> refused(socket, error)
      end
    end)
  end

  def handle_info({:row_action, "archive", %{"id" => id}}, socket) do
    with_workflow(socket, id, fn workflow ->
      confirm = [
        title: gettext("Archive \"%{name}\"?", name: workflow.name),
        body:
          gettext(
            "It leaves this list and starts nothing. Its %{runs} runs are kept. You can restore it from the Archived view.",
            runs: workflow.run_count || 0
          ),
        tone: :danger,
        confirm_label: gettext("Archive it"),
        reason: [
          label: gettext("Why"),
          placeholder: gettext("Replaced by a newer workflow"),
          required: true
        ]
      ]

      Ask.ask(socket, confirm, workflow, "do_archive", %{"id" => workflow.id})
    end)
  end

  def handle_info({:workflows_picked, kind, workflows}, socket) do
    {:noreply, ask_bulk(socket, to_string(kind), workflows)}
  end

  def handle_info({:form_saved, :create, %Workflow{} = workflow}, socket) do
    new_socket =
      socket
      |> Windows.close(@new_window)
      |> update(:form_round, &(&1 + 1))
      |> Toast.push(:ok, gettext("\"%{name}\" was created as a draft.", name: workflow.name),
        href: "#{@path}/#{workflow.id}",
        link_label: gettext("Open it")
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %Run{} = run}, socket) do
    name = socket.assigns.run_workflow && socket.assigns.run_workflow.name

    text =
      if run.sandbox,
        do: gettext("A sandbox run of \"%{name}\" started.", name: name),
        else: gettext("A run of \"%{name}\" started.", name: name)

    new_socket =
      socket
      |> Windows.close(@run_window)
      |> assign(:run_workflow, nil)
      |> Toast.push(:ok, text,
        href: "/admin/dashboard/automation/runs/#{run.id}",
        link_label: gettext("Follow it")
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_step, form_id, step}, socket),
    do: {:noreply, assign(socket, :new_step, {form_id, step})}

  def handle_info({:form_cancelled, Run}, socket),
    do: {:noreply, socket |> Windows.close(@run_window) |> assign(:run_workflow, nil)}

  def handle_info({:form_cancelled, _resource}, socket),
    do: {:noreply, Windows.close(socket, @new_window)}

  def handle_info({:toast_undo, {action, ids}}, socket) do
    {:noreply, undo(socket, action, ids)}
  end

  def handle_info({:put_flash, kind, message}, socket) do
    tone = if kind == :error, do: :error, else: :info
    {:noreply, Toast.push(socket, tone, message)}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  ## The address, written

  defp search(socket, q) do
    q = String.trim(q)

    case q == (socket.assigns.params["q"] || "") do
      true -> socket
      false -> patch(socket, %{"q" => q})
    end
  end

  defp patch(socket, changes, first_page? \\ true) do
    changes = if first_page?, do: Map.put(changes, "page", nil), else: changes
    params = Map.merge(socket.assigns.params, changes)
    query = UrlNames.query(params)
    push_patch(socket, to: if(query == "", do: @path, else: @path <> "?" <> query))
  end

  ## Reading one workflow

  defp with_workflow(socket, id, fun) do
    user = socket.assigns.current_user

    case Ash.get(Workflow, id,
           action: :read_any,
           actor: user,
           load: [:run_count, :shown_state, :live_version]
         ) do
      {:ok, workflow} ->
        {:noreply, fun.(workflow)}

      {:error, _not_found} ->
        {:noreply, toast(socket, :error, gettext("This workflow is not here any more."))}
    end
  end

  defp opts(socket, workflow), do: [actor: socket.assigns.current_user, tenant: workflow.site_id]

  defp blank(""), do: nil
  defp blank(text), do: text

  ## Asking about many

  defp ask_bulk(socket, _kind, []), do: socket

  defp ask_bulk(socket, "run_now", workflows) do
    total = length(workflows)
    idle = Enum.count(workflows, &(&1.shown_state in [:paused, :draft]))
    runnable = total - idle

    case runnable do
      0 ->
        text =
          gettext(
            "All %{total} are paused or drafts, so nothing can run. Turn them on or publish them first.",
            total: total
          )

        Toast.push(socket, :warn, text)

      _some ->
        body =
          gettext("Each one starts by hand with its usual input.") <>
            skipped_sentence(idle, total)

        confirm = [
          title: gettext("Run %{count} workflows now?", count: runnable),
          body: body,
          tone: :info,
          confirm_label: gettext("Start %{count} runs", count: runnable)
        ]

        socket
        |> assign(:picked, %{kind: "run_now", workflows: workflows})
        |> Ask.ask(confirm, nil, "do_bulk", %{"kind" => "run_now"})
    end
  end

  defp ask_bulk(socket, "pause", workflows) do
    confirm = [
      title: gettext("Pause %{count} workflows?", count: length(workflows)),
      body: gettext("New runs will not start. Runs that are going now finish."),
      tone: :warn,
      confirm_label: gettext("Pause them")
    ]

    socket
    |> assign(:picked, %{kind: "pause", workflows: workflows})
    |> Ask.ask(confirm, nil, "do_bulk", %{"kind" => "pause"})
  end

  defp ask_bulk(socket, "resume", workflows) do
    socket
    |> bulk("resume", workflows, %{})
    |> unpick()
  end

  defp ask_bulk(socket, "archive", workflows) do
    confirm = [
      title: gettext("Archive %{count} workflows?", count: length(workflows)),
      body:
        gettext(
          "They leave this list and start nothing. Their runs are kept, and you can restore them."
        ),
      tone: :danger,
      confirm_label: gettext("Archive them"),
      reason: [label: gettext("Why"), placeholder: gettext("No longer needed"), required: true]
    ]

    socket
    |> assign(:picked, %{kind: "archive", workflows: workflows})
    |> Ask.ask(confirm, nil, "do_bulk", %{"kind" => "archive"})
  end

  defp ask_bulk(socket, kind, workflows) when kind in ["lower_level", "move"] do
    socket
    |> assign(:picked, %{kind: kind, workflows: workflows})
    |> assign(:bulk_error, nil)
    |> Windows.open(@bulk_window)
  end

  defp skipped_sentence(0, _total), do: ""

  defp skipped_sentence(idle, total),
    do:
      " " <>
        gettext("%{idle} of the %{total} are paused or drafts and are skipped.",
          idle: idle,
          total: total
        )

  defp bulk_form_error("lower_level", %{"reason" => reason}) when is_binary(reason) do
    if String.trim(reason) == "", do: gettext("Please say why, in a few words."), else: nil
  end

  defp bulk_form_error("lower_level", _params), do: gettext("Please say why, in a few words.")
  defp bulk_form_error(_kind, _params), do: nil

  ## Doing it to many

  defp bulk(socket, "run_now", workflows, _params) do
    {runnable, idle} = Enum.split_with(workflows, &(&1.shown_state not in [:paused, :draft]))

    started =
      Enum.count(runnable, fn workflow ->
        match?(
          {:ok, _run},
          MishkaAutomation.start_run(%{workflow_id: workflow.id}, opts(socket, workflow))
        )
      end)

    text =
      ngettext("%{count} run started.", "%{count} runs started.", started) <>
        skipped_runs(length(idle)) <> failed_runs(length(runnable) - started)

    socket
    |> ran("run_now", length(workflows), started)
    |> Toast.push(:ok, text,
      navigate: "/admin/dashboard/automation/runs",
      link_label: gettext("See them")
    )
  end

  defp bulk(socket, "pause", workflows, _params) do
    active = Enum.filter(workflows, &(&1.state == :active))
    done = each(socket, active, &MishkaAutomation.pause_workflow(&1, &2))

    text =
      ngettext("%{count} workflow is paused.", "%{count} workflows are paused.", length(done))

    socket
    |> ran("pause", length(workflows), length(done))
    |> Toast.push(:ok, text, undo: {:resume, done})
  end

  defp bulk(socket, "resume", workflows, _params) do
    {drafts, others} = Enum.split_with(workflows, &(&1.state == :draft))
    paused = Enum.filter(others, &(&1.state == :paused))
    done = each(socket, paused, &MishkaAutomation.resume_workflow(&1, &2))

    text =
      ngettext("%{count} workflow is on.", "%{count} workflows are on.", length(done)) <>
        drafts_skipped(length(drafts))

    socket
    |> ran("resume", length(workflows), length(done))
    |> Toast.push(:ok, text, undo: {:pause, done})
  end

  defp bulk(socket, "archive", workflows, %{"reason" => reason}) do
    done = each(socket, workflows, &MishkaAutomation.archive_workflow(&1, %{reason: reason}, &2))

    text =
      ngettext(
        "%{count} workflow was archived.",
        "%{count} workflows were archived.",
        length(done)
      )

    socket
    |> ran("archive", length(workflows), length(done))
    |> Toast.push(:ok, text, undo: {:unarchive, done})
  end

  defp bulk(socket, "lower_level", workflows, %{"level" => level, "reason" => reason}) do
    level = String.to_integer(level)
    lower = Enum.filter(workflows, &(&1.level > level))
    done = each(socket, lower, &MishkaAutomation.lower_workflow_level(&1, level, reason, &2))

    text =
      gettext("%{count} workflows are at level %{level} or lower now.",
        count: length(workflows),
        level: level
      )

    socket
    |> ran("lower_level", length(workflows), length(done))
    |> Toast.push(:ok, text)
  end

  defp bulk(socket, "move", workflows, %{"project_id" => project_id}) do
    done = each(socket, workflows, &MishkaAutomation.move_workflow(&1, project_id, &2))
    project = Enum.find(socket.assigns.choices.projects, &(&1.id == project_id))
    name = project && project.name

    text =
      gettext("%{count} workflows moved to %{project}.", count: length(done), project: name)

    socket
    |> ran("move", length(workflows), length(done))
    |> Toast.push(:ok, text)
  end

  defp bulk(socket, _kind, _workflows, _params), do: socket

  defp each(socket, workflows, fun) do
    for workflow <- workflows,
        match?({:ok, _done}, fun.(workflow, opts(socket, workflow))),
        do: workflow.id
  end

  @bulk_event [:mishka_cms, :automation_bulk]

  @doc false
  def bulk_event, do: @bulk_event

  defp ran(socket, kind, picked, done) do
    :telemetry.execute(@bulk_event, %{picked: picked, done: done}, %{
      kind: kind,
      user_id: socket.assigns.current_user.id
    })

    socket
  end

  defp skipped_runs(0), do: ""

  defp skipped_runs(count),
    do: " " <> gettext("%{count} were skipped: paused or a draft.", count: count)

  defp failed_runs(0), do: ""

  defp failed_runs(count),
    do: " " <> gettext("%{count} could not start: open them to see why.", count: count)

  defp drafts_skipped(0), do: ""

  defp drafts_skipped(count),
    do:
      " " <>
        gettext("%{count} drafts were skipped: a draft is published from its own page.",
          count: count
        )

  defp unpick(socket) do
    js = JS.push("clear_selection", target: "##{@table}")
    push_event(socket, "gervaz:exec-js", %{target: @table, js: Jason.encode!(js.ops)})
  end

  ## Undo

  defp undo(socket, action, ids) do
    user = socket.assigns.current_user

    workflows =
      Workflow
      |> Ash.Query.for_read(:read_any, %{}, actor: user)
      |> Ash.Query.filter(id in ^ids)
      |> Ash.read!()

    fun =
      case action do
        :resume -> &MishkaAutomation.resume_workflow(&1, &2)
        :pause -> &MishkaAutomation.pause_workflow(&1, &2)
        :unarchive -> &MishkaAutomation.unarchive_workflow(&1, &2)
      end

    each(socket, workflows, fun)
    socket
  end

  ## Saying what happened

  defp toast(socket, tone, text, opts \\ []), do: Toast.push(socket, tone, text, opts)

  defp refused(socket, error) do
    Toast.push(socket, :error, MishkaGervaz.Errors.format_flash_message(error, Workflow))
  end

  ## What the filters and forms offer

  defp load_choices(socket) do
    case connected?(socket) do
      true ->
        user = socket.assigns.current_user
        start_async(socket, :choices, fn -> choices(user) end)

      false ->
        socket
    end
  end

  @impl true
  def handle_async(:choices, {:ok, choices}, socket) do
    first = List.first(choices.sites)

    new_socket =
      socket
      |> assign(:choices, choices)
      |> assign_new(:new_site, fn -> first && first.id end)
      |> then(
        &if(is_nil(&1.assigns.new_site) and first, do: assign(&1, :new_site, first.id), else: &1)
      )

    {:noreply, new_socket}
  end

  def handle_async(:choices, {:exit, _reason}, socket), do: {:noreply, socket}

  defp choices(user) do
    projects =
      Project
      |> Ash.Query.for_read(:read_any, %{}, actor: user)
      |> Ash.Query.load([:active_workflow_count, :site])
      |> Ash.Query.sort(name: :asc)
      |> Ash.read()
      |> rows()

    members =
      ProjectMember
      |> Ash.Query.for_read(:read_any, %{}, actor: user)
      |> Ash.Query.filter(role in [:editor, :publisher])
      |> Ash.Query.load(user: [:email])
      |> Ash.read()
      |> rows()

    %{
      projects:
        Enum.map(
          projects,
          &%{id: &1.id, label: project_label(&1, user), name: &1.name, site_id: &1.site_id}
        ),
      sites: projects |> Enum.map(& &1.site) |> Enum.reject(&is_nil/1) |> Enum.uniq_by(& &1.id),
      counts: Map.new(projects, &{&1.id, &1.active_workflow_count}),
      people: people(members, user)
    }
  end

  defp rows({:ok, rows}), do: rows
  defp rows({:error, _error}), do: []

  defp project_label(project, %{site_id: nil}),
    do: "#{project.name} · #{project.site && project.site.name}"

  defp project_label(project, _user), do: project.name

  defp people(members, user) do
    others =
      members
      |> Enum.uniq_by(& &1.user_id)
      |> Enum.reject(&(&1.user_id == user.id))
      |> Enum.map(&{MishkaAutomationWeb.Templates.WorkflowParts.email(&1.user), &1.user_id})

    [{to_string(user.email), user.id} | others]
  end

  attr(:name, :string, required: true)
  attr(:label, :string, required: true)
  attr(:value, :string, default: nil)
  attr(:options, :list, required: true)

  defp filter_select(assigns) do
    ~H"""
    <label class="block">
      <span class="mb-1.5 block text-[10.5px] font-bold text-[#6f6d68]">{@label}</span>
      <select
        name={@name}
        aria-label={@label}
        data-testid={"workflows-filter-#{@name}"}
        class="mk-field box-border h-[42px] w-full cursor-pointer rounded-[11px] border border-[#ecebe6] bg-white px-2.5 text-[12.5px] font-semibold text-[#3a382f] outline-none"
      >
        <option :for={{value, label} <- @options} value={value} selected={value == (@value || "")}>
          {label}
        </option>
      </select>
    </label>
    """
  end

  defp bulk_title(%{kind: "lower_level", workflows: workflows}),
    do: gettext("Lower the level of %{count} workflows", count: length(workflows))

  defp bulk_title(%{kind: "move", workflows: workflows}),
    do: gettext("Move %{count} workflows to a project", count: length(workflows))

  defp bulk_title(_picked), do: nil

  defp bulk_sub(%{kind: "lower_level"}),
    do: gettext("Lowering is instant. Going up again needs evidence.")

  defp bulk_sub(%{kind: "move"}),
    do: gettext("The project decides who may see, run and change them.")

  defp bulk_sub(_picked), do: nil

  @doc false
  def new_form_id(assigns), do: "new-workflow-form-#{assigns.form_round}-#{assigns.new_site}"

  @doc false
  def run_form_id(assigns), do: "run-form-#{assigns.form_round}"

  @doc false
  def new_next_step(assigns) do
    names = Enum.map(MishkaGervaz.Resource.Info.Form.steps(Workflow), & &1.name)
    shown = new_step(assigns.new_step, new_form_id(assigns), names)

    names
    |> Enum.drop_while(&(&1 != shown))
    |> Enum.at(1)
  end

  defp new_step({form_id, step}, form_id, _names), do: step
  defp new_step(_other, _form_id, [first | _]), do: first

  @doc false
  def new_form_user(%{current_user: %{site_id: nil} = user, new_site: site_id})
      when is_binary(site_id),
      do: AdminSite.acting(user, site_id)

  def new_form_user(%{current_user: user}), do: user

  @doc false
  def site_projects(%{current_user: %{site_id: nil}, new_site: site_id, choices: choices}),
    do: for(%{site_id: ^site_id} = project <- choices.projects, do: {project.name, project.id})

  def site_projects(%{choices: choices}), do: Enum.map(choices.projects, &{&1.name, &1.id})

  @doc false
  def window_ids, do: %{new: @new_window, run: @run_window, bulk: @bulk_window}

  @doc false
  def acting(user, nil), do: user
  def acting(%{site_id: nil} = user, site_id), do: AdminSite.acting(user, site_id)
  def acting(user, _site_id), do: user

  @doc false
  def run_defaults(workflow) do
    names =
      case workflow.live_version || %{definition: workflow.draft} do
        %{definition: %{"inputs" => %{"fields" => [_ | _] = fields}}} ->
          Enum.map(fields, & &1["name"])

        _none ->
          ["input"]
      end

    %{workflow_id: workflow.id, sandbox: workflow.state == :draft, input_names: names}
  end

  @doc false
  def run_note(1), do: gettext("Level 1: it asks before every action.")
  def run_note(4), do: gettext("Level 4: it runs alone and reports after.")

  def run_note(level),
    do:
      gettext("Level %{level}: it asks before outside actions it is unsure about.", level: level)

  @doc false
  def table_id, do: @table
end
