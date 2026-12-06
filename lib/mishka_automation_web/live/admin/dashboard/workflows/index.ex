# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Workflows.Index do
  @moduledoc """
  The Workflows page (#28) at `/admin/dashboard/automation/workflows`: every workflow of the site,
  or of every site for a master on All sites, as lanes or a board, the archived ones apart, with
  the filters, the bulk actions and the two forms of #28.

  "From a template" in the head opens the Templates page; the "New workflow" form's own "From a
  template" picks a template and sends the person to its one-click window there
  (`{:template_picked, key}`, `MishkaAutomationWeb.Routes.use_template_path/1`).

  The page is thin. The list is `MishkaAutomation.Workflow`'s gervaz table (its templates draw
  the design); the page owns the address, in #28's own parameters (`q`, `project`, `owner`,
  `level`, `trigger`, `state`, `view`, `scope`, `page`, `per`), which every control of the list
  changes and the table reads back (`MishkaCmsCoreWeb.Live.Admin.UrlNames`). It asks before it
  acts (`MishkaCmsCoreWeb.Live.Admin.Ask`, with a reason where #28 asks why), opens the forms in
  windows (`MishkaCmsCoreWeb.Live.Admin.Windows`; the bulk "Lower the level" and "Move" are the
  gervaz forms `MishkaAutomation.Workflow.Page.LowerManyForm` and `MoveForm`, whose answer the page
  acts on) and says what happened in toasts with Undo
  (`MishkaGervaz.Toast`). The rows follow their workflows and runs live through the table's own
  realtime (`MishkaGervaz.Table.Realtime`).

  The filter row's Project and Owner are the table's comboboxes, which search the projects and
  people the reader sees and hand a pick to the page for its address
  (`MishkaAutomationWeb.PageFilters`); Level and Starts from are the page's own lists. The
  projects with their counts, for the first step, are read once, after the page connects. The count of sites a master on All sites
  reads in the line under the title is every active site's, from the site cache
  (`MishkaCmsCore.Runtime.States.SiteState`), so it is right before the page connects and counts a
  site that has no project yet.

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

  alias MishkaAutomation.{Project, Run, Workflow}
  alias MishkaAutomation.Workflow.Page.{LowerManyForm, MoveForm}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.{Design, PageFilters, Pickers, Routes}
  alias MishkaAutomationWeb.UIAdapter
  alias MishkaAutomationWeb.Workflow.Actions
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, UrlNames, Windows}
  alias MishkaGervaz.Form.Web.Live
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
      |> assign(:new_step, %{})
      |> assign(:run_workflow, nil)
      |> assign(:picked, nil)
      |> assign(:choices, %{projects: [], counts: %{}, loaded?: false})
      |> assign(:site_count, length(SiteState.get_active_sites()))
      |> assign(:new_defaults, new_defaults(socket.assigns.current_user))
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
      |> open_new(params)

    {:noreply, new_socket}
  end

  # `?new=1` opens the "New workflow" form, as One step type's "Use it in a new workflow" asks,
  # then leaves the address, so a reload does not open it again.
  defp open_new(socket, %{"new" => "1"}) do
    case connected?(socket) do
      true -> socket |> fresh_defaults() |> Windows.open(@new_window) |> patch(%{}, false)
      false -> socket
    end
  end

  defp open_new(socket, _params), do: socket

  ## The address

  @impl true
  def handle_event("new_workflow", _params, socket), do: {:noreply, fresh_defaults(socket)}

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

  def handle_event("do_pause", %{"id" => id, "reason" => reason}, socket),
    do: {:noreply, Actions.pause(socket, id, reason)}

  def handle_event("do_archive", %{"id" => id, "reason" => reason}, socket),
    do: {:noreply, Actions.archive(socket, id, reason)}

  def handle_event("restore", %{"id" => id}, socket),
    do: {:noreply, Actions.restore(socket, id)}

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

  def handle_event("bulk_cancel", _params, socket),
    do: {:noreply, socket |> Windows.close(@bulk_window) |> assign(:picked, nil)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  ## What the table and the forms say

  @impl true
  def handle_info({:row_action, "run_now", %{"id" => id}}, socket) do
    new_socket =
      Actions.with_workflow(socket, id, fn workflow ->
        socket
        |> assign(:run_workflow, workflow)
        |> update(:form_round, &(&1 + 1))
        |> Windows.open(@run_window)
      end)

    {:noreply, new_socket}
  end

  def handle_info({:row_action, "pause", %{"id" => id}}, socket),
    do: {:noreply, Actions.with_workflow(socket, id, &Actions.ask_pause(socket, &1))}

  def handle_info({:row_action, "resume", %{"id" => id}}, socket),
    do: {:noreply, Actions.resume(socket, id)}

  def handle_info({:row_action, "archive", %{"id" => id}}, socket),
    do: {:noreply, Actions.with_workflow(socket, id, &Actions.ask_archive(socket, &1))}

  def handle_info({:workflows_picked, kind, workflows}, socket) do
    {:noreply, ask_bulk(socket, to_string(kind), workflows)}
  end

  def handle_info({:form_saved, :create, %Workflow{} = workflow}, socket) do
    new_socket =
      socket
      |> Windows.close(@new_window)
      |> put_flash(:info, gettext("\"%{name}\" was created as a draft.", name: workflow.name))
      |> Routes.open_editor(workflow.id)

    {:noreply, new_socket}
  end

  def handle_info({:template_picked, key}, socket),
    do: {:noreply, push_navigate(socket, to: Routes.use_template_path(key))}

  def handle_info({:site_picked, Workflow, site_id}, socket) do
    defaults =
      Map.merge(socket.assigns.new_defaults, site_defaults(socket.assigns.current_user, site_id))

    if defaults.project_id,
      do: Live.put_values(new_form_id(socket.assigns), %{project_id: defaults.project_id})

    {:noreply, assign(socket, :new_defaults, defaults)}
  end

  def handle_info({:form_saved, :create, %Run{} = run}, socket) do
    name = socket.assigns.run_workflow && socket.assigns.run_workflow.name

    new_socket =
      socket
      |> Windows.close(@run_window)
      |> assign(:run_workflow, nil)
      |> Actions.started(run, name)

    {:noreply, new_socket}
  end

  def handle_info({:form_step, form_id, step}, socket),
    do: {:noreply, assign(socket, :new_step, %{form_id => step})}

  def handle_info({:form_saved, :create, %LowerManyForm{} = answer}, socket),
    do: {:noreply, bulk_answered(socket, "lower_level", answer)}

  def handle_info({:form_saved, :create, %MoveForm{} = answer}, socket),
    do: {:noreply, bulk_answered(socket, "move", answer)}

  def handle_info({:form_cancelled, resource}, socket) when resource in [LowerManyForm, MoveForm],
    do: {:noreply, socket |> Windows.close(@bulk_window) |> assign(:picked, nil)}

  def handle_info({:form_cancelled, Run}, socket),
    do: {:noreply, socket |> Windows.close(@run_window) |> assign(:run_workflow, nil)}

  def handle_info({:form_cancelled, _resource}, socket),
    do: {:noreply, Windows.close(socket, @new_window)}

  def handle_info({:page_filter, name, value}, socket) when name in @filters,
    do: {:noreply, patch(socket, %{name => value})}

  def handle_info({:toast_undo, {action, ids}}, socket),
    do: {:noreply, Actions.undo(socket, action, ids)}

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
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(@bulk_window)
  end

  defp bulk_answered(socket, kind, answer) do
    case socket.assigns.picked do
      %{kind: ^kind, workflows: workflows} ->
        socket
        |> Windows.close(@bulk_window)
        |> assign(:picked, nil)
        |> bulk(kind, workflows, answer)
        |> unpick()

      _gone ->
        socket
    end
  end

  defp skipped_sentence(0, _total), do: ""

  defp skipped_sentence(idle, total),
    do:
      " " <>
        gettext("%{idle} of the %{total} are paused or drafts and are skipped.",
          idle: idle,
          total: total
        )

  ## Doing it to many

  defp bulk(socket, "run_now", workflows, _params) do
    {runnable, idle} = Enum.split_with(workflows, &(&1.shown_state not in [:paused, :draft]))

    started =
      Enum.count(runnable, fn workflow ->
        match?(
          {:ok, _run},
          MishkaAutomation.start_run(
            %{workflow_id: workflow.id},
            Actions.opts(socket, workflow)
          )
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
    done = Actions.each(socket, active, &MishkaAutomation.pause_workflow(&1, &2))

    text =
      ngettext("%{count} workflow is paused.", "%{count} workflows are paused.", length(done))

    socket
    |> ran("pause", length(workflows), length(done))
    |> Toast.push(:ok, text, undo: {:resume, done})
  end

  defp bulk(socket, "resume", workflows, _params) do
    {drafts, others} = Enum.split_with(workflows, &(&1.state == :draft))
    paused = Enum.filter(others, &(&1.state == :paused))
    done = Actions.each(socket, paused, &MishkaAutomation.resume_workflow(&1, &2))

    text =
      ngettext("%{count} workflow is on.", "%{count} workflows are on.", length(done)) <>
        drafts_skipped(length(drafts))

    socket
    |> ran("resume", length(workflows), length(done))
    |> Toast.push(:ok, text, undo: {:pause, done})
  end

  defp bulk(socket, "archive", workflows, %{"reason" => reason}) do
    done =
      Actions.each(
        socket,
        workflows,
        &MishkaAutomation.archive_workflow(&1, %{reason: reason}, &2)
      )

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

  defp bulk(socket, "lower_level", workflows, %LowerManyForm{level: level, reason: reason}) do
    lower = Enum.filter(workflows, &(&1.level > level))

    done =
      Actions.each(socket, lower, &MishkaAutomation.lower_workflow_level(&1, level, reason, &2))

    text =
      gettext("%{count} workflows are at level %{level} or lower now.",
        count: length(workflows),
        level: level
      )

    socket
    |> ran("lower_level", length(workflows), length(done))
    |> Toast.push(:ok, text)
  end

  defp bulk(socket, "move", workflows, %MoveForm{project_id: project_id}) do
    done = Actions.each(socket, workflows, &MishkaAutomation.move_workflow(&1, project_id, &2))
    project = Enum.find(socket.assigns.choices.projects, &(&1.id == project_id))
    name = project && project.name

    text =
      gettext("%{count} workflows moved to %{project}.", count: length(done), project: name)

    socket
    |> ran("move", length(workflows), length(done))
    |> Toast.push(:ok, text)
  end

  defp bulk(socket, _kind, _workflows, _params), do: socket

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

  ## What the filters and forms offer

  defp load_choices(socket) do
    case connected?(socket) do
      true ->
        user = socket.assigns.current_user
        MishkaGervaz.Messages.start_async(socket, :choices, fn -> choices(user) end)

      false ->
        socket
    end
  end

  @impl true
  def handle_async(:choices, {:ok, choices}, socket),
    do: {:noreply, assign(socket, :choices, choices)}

  def handle_async(:choices, {:exit, _reason}, socket), do: {:noreply, socket}

  defp choices(user) do
    projects =
      Project
      |> Ash.Query.for_read(:read_any, %{}, actor: user)
      |> Ash.Query.load([:active_workflow_count, :site])
      |> Ash.Query.sort(name: :asc)
      |> Ash.read()
      |> rows()

    %{
      projects:
        Enum.map(
          projects,
          &%{id: &1.id, label: project_label(&1, user), name: &1.name, site_id: &1.site_id}
        ),
      loaded?: true,
      counts: Map.new(projects, &{&1.id, &1.active_workflow_count})
    }
  end

  # What the New workflow form offers on the site it works in: whether the site has a project the
  # person may make a workflow in (else it names a new one), and whether they may make one. A site
  # admin's form knows its site at once; a master's once a site is picked in it.
  defp new_defaults(user) do
    base = %{
      new_project: Project.default_name(),
      owner_id: user.id,
      answered_by: [user.id]
    }

    case user.site_id do
      nil -> base
      site_id -> Map.merge(base, site_defaults(user, site_id))
    end
  end

  # Read each time the form opens and each time a master picks a site, so a project made since
  # (by the first workflow, or on the Projects page) is picked, never named again as a new one.
  defp site_defaults(user, site_id) do
    project = Pickers.default_project(user, site_id)

    %{
      site_id: site_id,
      has_project: project != nil,
      project_id: project && project.id,
      may_make_project: may_make_project?(user, site_id)
    }
  end

  defp fresh_defaults(%{assigns: %{current_user: user, new_defaults: was}} = socket) do
    defaults =
      case was[:site_id] do
        site_id when is_binary(site_id) ->
          Map.merge(new_defaults(user), site_defaults(user, site_id))

        _none ->
          new_defaults(user)
      end

    assign(socket, :new_defaults, defaults)
  end

  defp may_make_project?(%{site_id: nil}, _site_id), do: true

  defp may_make_project?(user, site_id),
    do: Ash.can?({Project, :create, %{name: "-"}}, user, tenant: site_id)

  defp rows({:ok, rows}), do: rows
  defp rows({:error, _error}), do: []

  defp project_label(project, %{site_id: nil}),
    do: "#{project.name} · #{project.site && project.site.name}"

  defp project_label(project, _user), do: project.name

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
  def new_form_id(assigns), do: "new-workflow-form-#{assigns.form_round}"

  @doc false
  def bulk_form_id(assigns), do: "bulk-form-#{assigns.form_round}"

  @doc false
  def bulk_form(%{kind: "lower_level"}), do: LowerManyForm
  def bulk_form(%{kind: "move"}), do: MoveForm

  @doc """
  What a bulk window's form starts with: the four levels to lower to, or the site of the picked
  workflows whose projects Move offers (none when they are of several sites).
  """
  def bulk_defaults(%{kind: "lower_level"}) do
    levels =
      for level <- 1..4,
          do:
            {gettext("Level %{level}", level: level) <> " · " <> Design.level(level).rule, level}

    %{levels: levels, level: 1}
  end

  def bulk_defaults(%{kind: "move", workflows: workflows}) do
    case workflows |> Enum.map(& &1.site_id) |> Enum.uniq() do
      [site_id] -> %{site_id: site_id}
      _several -> %{}
    end
  end

  @doc false
  def run_form_id(assigns), do: "run-form-#{assigns.form_round}"

  @doc """
  Whether the page shows its first step, "Create your first workflow": what it offers is read, no
  filter is on, and none of the projects the person sees holds a workflow yet.
  """
  def first_workflow?(%{choices: %{loaded?: true, counts: counts}, params: params}),
    do: Enum.sum(Map.values(counts)) == 0 and Map.take(params, @filters) |> Enum.all?(&blank?/1)

  def first_workflow?(_assigns), do: false

  defp blank?({_name, value}), do: value in [nil, ""]

  @doc false
  def window_ids, do: %{new: @new_window, run: @run_window, bulk: @bulk_window}

  @doc false
  def acting(user, nil), do: user
  def acting(%{site_id: nil} = user, site_id), do: AdminSite.acting(user, site_id)
  def acting(user, _site_id), do: user

  @doc false
  def run_defaults(workflow), do: Actions.run_defaults(workflow)

  @doc false
  def run_note(level), do: Actions.run_note(level)

  @doc false
  def table_id, do: @table
end
