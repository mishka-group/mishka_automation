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
  (`{:template_picked, key}`, `MishkaAutomationWeb.Routes.use_template_path/1`). Its cards are the
  site's featured templates, or its newest (`MishkaAutomationWeb.FieldTypes.TemplateCards`); the
  page follows the site's template topic (`MishkaAutomation.Topics.templates/1`), and a template
  featured, saved or changed elsewhere draws the cards again without a reload.

  The page is thin. The list is `MishkaAutomation.Workflow`'s gervaz table (its templates draw
  the design); the page owns the address, in #28's own parameters (`q`, `project`, `owner`,
  `level`, `trigger`, `version`, `state`, `sort`, `view`, `scope`, `page`, `per`), which every control of the list
  changes and the table reads back (`MishkaCmsCoreWeb.Live.Admin.UrlNames`). `view` is the
  table's template: the table's own switcher hands its press to the page
  (`{:view_picked, name}`, `MishkaAutomationWeb.Templates.WorkflowParts.view_picked/2`), and a
  filter, a search, a state chip or Clear keep it. A Board column's "<n> more" is the table's own
  (`"load_more_group"`): it adds the column's next cards in place and leaves the address as it is.
  `scope=archived` is the table's archived view (`url_state` `archive_status`), always drawn as lanes.

  `sort` is what the lanes are sorted by and which way (`changed`, `changed:asc`;
  `MishkaAutomation.Workflow.Page.Lanes.order/2`), the newest first when it is left out or names no
  order. It is no filter, so Clear keeps it, and so does the Board, whose columns are the states and
  show no order.

  The page asks before it acts (`MishkaCmsCoreWeb.Live.Admin.Ask`, with a reason where #28 asks why),
  opens the forms in windows (`MishkaCmsCoreWeb.Live.Admin.Windows`; the bulk "Lower the level" and "Move" are the
  gervaz forms `MishkaAutomation.Workflow.Page.LowerManyForm` and `MoveForm`, whose answer the page
  acts on) and says what happened in toasts with Undo
  (`MishkaGervaz.Toast`). The rows follow their workflows and runs live through the table's own
  realtime (`MishkaGervaz.Table.Realtime`). An archived row's Delete asks "Delete … for good?" with
  the name to type (`MishkaAutomationWeb.Workflow.Actions.ask_delete/2`), and the row leaves every
  open list on the workflow's `destroyed` broadcast.

  The filter row is the table's own filters (`MishkaAutomationWeb.PageFilters`): Search, Level and
  Starts from change the table, which tells the page the new values for its address; Project and
  Owner are comboboxes that search the projects and people the reader sees and hand a pick to the
  page the same way. The
  projects with their counts, for the first step and the "Create your first workflow" banner, are
  read after the page connects, and again once for a burst of workflow or project changes the
  table hears (its realtime hands them to the page too, `halt: false`). The count of sites a master on All sites
  reads in the line under the title is every active site's, from the site cache
  (`MishkaCmsCore.Runtime.States.SiteState`), so it is right before the page connects and counts a
  site that has no project yet.

  A bulk action changes up to `MishkaAutomation.Bulk.at_once/0` workflows here, before it answers.
  More of them are a work in the background (`MishkaAutomation.Bulk`), which the band over the list
  follows (`MishkaAutomationWeb.Workflow.BulkBand`): its progress and Stop, then what it did, what it
  left as it was and why, and its Undo.

  ## Telemetry

    * `[:mishka_cms, :automation_bulk]` when a bulk action the page did itself has run, with the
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

  alias MishkaAutomation.Bulk
  alias MishkaAutomation.Bulk.Words

  alias MishkaAutomation.{
    Drafter,
    People,
    Project,
    ProjectMember,
    Run,
    SavedTemplate,
    TemplateFeature,
    Topics,
    Workflow
  }

  alias MishkaAutomation.Project.Own
  alias MishkaAutomation.Workflow.Page.{Lanes, LowerManyForm, MoveForm}
  alias MishkaAutomation.Workflow.StarterPermission
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.{Design, Helpers, PageFilters, Pickers, Routes, SidebarMenu}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers, as: Params
  alias MishkaAutomationWeb.UIAdapter
  alias MishkaAutomationWeb.Workflow.{Actions, BulkBand}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, UrlNames, Windows}
  alias MishkaGervaz.Form.Web.Live
  alias MishkaGervaz.Toast
  alias MishkaGervaz.UIAdapters.Tailwind
  alias Phoenix.LiveView.JS

  @path "/admin/dashboard/automation/workflows"
  @table "workflows-table"
  @unpick "workflows-unpick"
  @new_window "new-workflow-window"
  @run_window "run-window"
  @bulk_window "bulk-window"
  @params ~w(q site project owner level trigger version state sort view scope page per)
  @filters ~w(q site project owner level trigger version state)
  @form_filters ~w(q level trigger version)
  @names [
    prefix: "wf",
    filters: [:q, :site, :project, :owner, :level, :trigger, :version, :state],
    template: {"view", %{"lanes" => :workflow_lanes, "board" => :workflow_board}},
    page: "page",
    page_size: "per",
    others: [archive_status: {"scope", %{"archived" => :archived}}],
    defaults: %{"view" => "lanes"}
  ]
  @views %{workflow_lanes: "lanes", workflow_board: "board"}

  @impl true
  def mount(_params, _session, %{assigns: %{current_user: user}} = socket) do
    new_socket =
      socket
      |> assign(:page_title, gettext("Workflows"))
      |> assign(:params, %{})
      |> assign(:url_state, nil)
      |> assign(:form_round, 0)
      |> assign(:new_step, %{})
      |> assign(run_workflow: nil, run_off: nil, run_refusal: nil)
      |> assign(:picked, nil)
      |> assign(:choices, %{projects: [], counts: %{}, loaded?: false})
      |> assign(:site_count, length(SiteState.get_active_sites()))
      |> assign(:new_defaults, new_defaults(user, user.site_id))
      |> Windows.attach(start_over: :form_round)
      |> Leave.attach(params: ["new"])
      |> Toast.attach()
      |> BulkBand.attach()
      |> MishkaAutomationWeb.Live.tables(
        &(Topics.templates(&1) ++ Topics.members(&1)),
        &templates_seen/1,
        halt: false
      )
      |> MishkaAutomationWeb.Live.newer([@table])
      |> MishkaAutomationWeb.Live.off()
      |> load_choices()

    {:ok, new_socket}
  end

  @impl true
  def handle_params(params, uri, socket) do
    own = Params.address(params, @params, ~w(site project owner))
    # Written each time: a table that is given no order keeps the one it has.
    drawn = drawn(own)
    url_state = drawn |> UrlNames.decode(uri, Workflow, @names) |> Map.put(:sort, sort(drawn))

    new_socket =
      socket
      |> assign(:params, own)
      |> assign(:url_state, url_state)
      |> open_new(params)

    {:noreply, new_socket}
  end

  # `?new=1` opens the "New workflow" form, as One step type's "Use it in a new workflow" asks, and
  # `?new=empty` and `?new=describe` open it on "Start empty" and "Describe it", as the Templates page's
  # two buttons ask; then it leaves
  # the address, so a reload does not open it again.
  defp open_new(socket, %{"new" => new}) when new in ["1", "empty", "describe"] do
    case {connected?(socket), may_make?(socket.assigns)} do
      {true, true} ->
        socket
        |> fresh_defaults()
        |> update(:new_defaults, &start_with(&1, new))
        |> Windows.open(@new_window)
        |> patch(%{}, false)

      {true, false} ->
        socket |> Toast.push(:info, Own.no_role()) |> patch(%{}, false)

      _not_yet ->
        socket
    end
  end

  defp open_new(socket, _params), do: socket

  # The archived ones are lanes whatever view the address names: the Board has no column for them.
  defp drawn(%{"scope" => "archived"} = params), do: Map.put(params, "view", "lanes")
  defp drawn(params), do: params

  # The Board's columns are the states, the newest first in each.
  defp sort(%{"view" => "board"}), do: nil |> Lanes.order(true) |> Lanes.sort()
  defp sort(params), do: params |> order(params["sort"]) |> Lanes.sort()

  defp order(params, words), do: Lanes.order(words, params["scope"] != "archived")

  defp start_with(defaults, new) when new in ["empty", "describe"],
    do: Map.put(defaults, :start_with, new)

  defp start_with(defaults, _new), do: defaults

  ## The address

  @impl true
  def handle_event("new_workflow", _params, socket), do: {:noreply, fresh_defaults(socket)}

  def handle_event("filter", params, socket),
    do: {:noreply, patch(socket, PageFilters.changes(params, @form_filters))}

  def handle_event("sort", %{"sort" => words}, socket) do
    order = order(socket.assigns.params, words)
    {:noreply, patch(socket, %{"sort" => Lanes.order_word(order)})}
  end

  def handle_event("scope", %{"scope" => "active"}, socket),
    do: {:noreply, patch(socket, %{"scope" => "active"})}

  # An archived workflow has no shown state, so a picked chip would hide them all.
  def handle_event("scope", %{"scope" => "archived"}, socket),
    do: {:noreply, patch(socket, %{"scope" => "archived", "state" => nil})}

  def handle_event("chip", %{"state" => state}, socket) do
    picked = if socket.assigns.params["state"] == state, do: nil, else: state
    {:noreply, patch(socket, %{"state" => picked})}
  end

  def handle_event("clear", _params, socket),
    do: {:noreply, patch(socket, Map.new(@filters, &{&1, nil}))}

  def handle_event("per", %{"per" => per}, socket) when is_binary(per),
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

  def handle_event("delete", %{"id" => id}, socket),
    do: {:noreply, Actions.with_workflow(socket, id, &Actions.ask_delete(socket, &1))}

  def handle_event("do_delete", %{"id" => id}, socket) do
    new_socket =
      Actions.with_workflow(socket, id, fn workflow ->
        {_done, said} = Actions.delete(socket, workflow)
        said
      end)

    {:noreply, new_socket}
  end

  ## Many workflows

  def handle_event("do_bulk", %{"kind" => kind} = params, socket) do
    case socket.assigns.picked do
      %{kind: picked_kind, workflows: workflows} when picked_kind == kind ->
        new_socket =
          socket
          |> assign(:picked, nil)
          |> change(kind, workflows, params)
          |> unpick()

        {:noreply, new_socket}

      _gone ->
        {:noreply, socket}
    end
  end

  def handle_event("run_resume", _params, %{assigns: %{run_workflow: %{id: id}}} = socket) do
    resumed = Actions.resume(socket, id)
    new_socket = Actions.with_workflow(resumed, id, &assign(resumed, :run_workflow, &1))
    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  ## What the table and the forms say

  @impl true
  def handle_info({:row_action, "run_now", %{"id" => id}}, socket) do
    new_socket =
      Actions.with_workflow(socket, id, fn workflow ->
        socket
        |> assign(
          run_workflow: workflow,
          run_off: Actions.off_note(workflow, socket.assigns.current_user),
          run_refusal: Actions.start_refusal(workflow, socket.assigns.current_user)
        )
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
      |> put_flash(:info, gettext("\"{$name}\" was created as a draft.", name: workflow.name))
      |> Routes.open_editor(workflow.id)

    {:noreply, new_socket}
  end

  def handle_info({:template_picked, key}, socket),
    do: {:noreply, push_navigate(socket, to: Routes.use_template_path(key))}

  def handle_info({:site_picked, Workflow, site_id}, socket) do
    defaults =
      socket.assigns.new_defaults
      |> Map.merge(site_defaults(socket.assigns.current_user, site_id, filtered(socket)))
      |> Map.put(:drafter, Drafter.ready(site_id))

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

  def handle_info({:view_picked, name}, socket) when is_map_key(@views, name),
    do: {:noreply, patch(socket, %{"view" => @views[name], "scope" => nil})}

  def handle_info({:page_filter, name, value}, socket) when name in @filters,
    do: {:noreply, patch(socket, %{name => value})}

  def handle_info({:toast_undo, {action, ids}}, socket),
    do: {:noreply, Actions.undo(socket, action, ids)}

  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %Ash.Notifier.Notification{resource: resource}},
        socket
      )
      when resource in [SavedTemplate, TemplateFeature],
      do: {:noreply, templates_seen(socket)}

  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %Ash.Notifier.Notification{resource: resource}},
        socket
      )
      when resource in [Workflow, Project, ProjectMember],
      do: {:noreply, LivePage.soon(socket, &heard/1)}

  def handle_info({:put_flash, kind, message}, socket) do
    tone = if kind == :error, do: :error, else: :info
    {:noreply, Toast.push(socket, tone, message)}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  # A person with no role in a project may have been given one: what they may do is read again.
  defp heard(socket) do
    case may_make?(socket.assigns) do
      true -> load_choices(socket)
      false -> socket |> fresh_defaults() |> load_choices()
    end
  end

  # A saved template or a template switched on or off elsewhere: the New workflow form offers it.
  defp templates_seen(%{assigns: %{current_user: user}} = socket),
    do: update(socket, :new_defaults, &Map.put(&1, :gallery, Pickers.gallery(user, &1[:site_id])))

  ## The address, written

  defp patch(socket, changes, first_page? \\ true) do
    changes = if first_page?, do: Map.put(changes, "page", nil), else: changes
    params = Map.merge(socket.assigns.params, changes)
    query = UrlNames.query(params)
    push_patch(socket, to: if(query == "", do: @path, else: @path <> "?" <> query))
  end

  ## Asking about many

  # Picked here, then archived or moved out of the list in another tab or by another person.
  defp ask_bulk(socket, _kind, []) do
    socket
    |> Toast.push(
      :info,
      gettext("None of the workflows you picked is in this list any more. Nothing was done.")
    )
    |> unpick()
  end

  defp ask_bulk(socket, "run_now", workflows) do
    total = length(workflows)
    {runnable, idle, refused} = startable(socket, workflows)

    case {runnable, refused} do
      {0, []} ->
        text =
          gettext(
            "All {$total} are paused or drafts, so nothing can run. Turn them on or publish them first.",
            total: total
          )

        Toast.push(socket, :warn, text)

      {0, _some} ->
        text =
          gettext("Nothing can run.") <>
            skipped_sentence(idle, total) <> refused_sentence(refused, total)

        Toast.push(socket, :warn, text)

      _some ->
        body =
          gettext("Each one starts by hand with its usual input.") <>
            skipped_sentence(idle, total) <>
            refused_sentence(refused, total) <> in_background_sentence(workflows)

        confirm = [
          title:
            gettext(
              ".input {$count :number}\n.match $count\none {{Run 1 workflow now?}}\n* {{Run {$count} workflows now?}}",
              count: runnable
            ),
          body: body,
          tone: :info,
          confirm_label:
            gettext(
              ".input {$count :number}\n.match $count\none {{Start 1 run}}\n* {{Start {$count} runs}}",
              count: runnable
            )
        ]

        socket
        |> assign(:picked, %{kind: "run_now", workflows: workflows})
        |> Ask.ask(confirm, nil, "do_bulk", %{"kind" => "run_now"})
    end
  end

  defp ask_bulk(socket, "pause", workflows) do
    confirm = [
      title:
        gettext(
          ".input {$count :number}\n.match $count\none {{Pause 1 workflow?}}\n* {{Pause {$count} workflows?}}",
          count: length(workflows)
        ),
      body:
        gettext("New runs will not start. Runs that are going now finish.") <>
          Actions.run_by(socket, workflows) <> in_background_sentence(workflows),
      tone: :warn,
      confirm_label: gettext("Pause them")
    ]

    socket
    |> assign(:picked, %{kind: "pause", workflows: workflows})
    |> Ask.ask(confirm, nil, "do_bulk", %{"kind" => "pause"})
  end

  defp ask_bulk(socket, "resume", workflows) do
    socket
    |> change("resume", workflows, %{})
    |> unpick()
  end

  defp ask_bulk(socket, "archive", workflows) do
    confirm = [
      title:
        gettext(
          ".input {$count :number}\n.match $count\none {{Archive 1 workflow?}}\n* {{Archive {$count} workflows?}}",
          count: length(workflows)
        ),
      body:
        archive_body(Enum.any?(workflows, &((&1.run_count || 0) > 0))) <>
          Actions.ended_with(workflows) <>
          Actions.run_by(socket, workflows) <> in_background_sentence(workflows),
      tone: :danger,
      confirm_label: gettext("Archive them"),
      reason: [label: gettext("Why"), placeholder: gettext("No longer needed"), required: true]
    ]

    socket
    |> assign(:picked, %{kind: "archive", workflows: workflows})
    |> Ask.ask(confirm, nil, "do_bulk", %{"kind" => "archive"})
  end

  # Change the budget opens the budget form of Trust and budgets with the picked workflows, at
  # most as many as one save sets.
  defp ask_bulk(socket, "budget", workflows) do
    most = MishkaAutomation.Trust.BudgetForm.most()

    case length(workflows) > most do
      true ->
        Toast.push(
          socket,
          :info,
          gettext("A budget is set for at most {$count} workflows at once. Pick fewer.",
            count: most
          )
        )

      false ->
        push_navigate(socket,
          to: MishkaAutomationWeb.Trust.Budgets.Form.path(workflows: Enum.map(workflows, & &1.id))
        )
    end
  end

  defp ask_bulk(socket, kind, workflows) when kind in ["lower_level", "move"] do
    socket
    |> assign(:picked, %{kind: kind, workflows: workflows})
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(@bulk_window)
  end

  defp archive_body(true),
    do:
      gettext(
        "They leave this list and start nothing. Their runs are kept, and you can restore them."
      )

  defp archive_body(false),
    do: gettext("They leave this list and start nothing. You can restore them.")

  defp bulk_answered(socket, kind, answer) do
    case socket.assigns.picked do
      %{kind: ^kind, workflows: workflows} ->
        socket
        |> Windows.close(@bulk_window)
        |> assign(:picked, nil)
        |> change(kind, workflows, answer)
        |> unpick()

      _gone ->
        socket
    end
  end

  defp skipped_sentence(0, _total), do: ""

  defp skipped_sentence(idle, total),
    do:
      " " <>
        gettext("{$idle} of the {$total} are paused or drafts and are skipped.",
          idle: idle,
          total: total
        )

  # Of the picked workflows, how many a start of many starts, how many are paused or drafts, and which
  # ask a CMS permission the person does not hold: their permissions are read once.
  defp startable(socket, workflows) do
    user = AccessPermissions.with_permissions(socket.assigns.current_user)
    {idle, live} = Enum.split_with(workflows, &(&1.shown_state in [:paused, :draft]))
    {free, refused} = Enum.split_with(live, &StarterPermission.holds?(&1, user))
    {length(free), length(idle), refused}
  end

  @named_at_once 3

  # The permissions are named in words, as the refusal of one workflow names it: one read.
  defp refused_sentence([], _total), do: ""

  defp refused_sentence(refused, total) do
    {named, more} =
      refused |> Enum.map(& &1.starter_permission) |> Enum.uniq() |> Enum.split(@named_at_once)

    permissions = named |> StarterPermission.all_in_words() |> Enum.join(", ")
    " " <> need_text(refused, total, if(more == [], do: permissions, else: permissions <> ", …"))
  end

  defp need_text([_only], 1, permissions) do
    gettext("It needs a CMS permission you do not hold: {$permissions}.",
      permissions: permissions
    )
  end

  defp need_text(refused, total, permissions) do
    gettext(
      ".input {$count :number}\n.match $count\none {{1 of the {$total} needs a CMS permission you do not hold: {$permissions}.}}\n* {{{$count} of the {$total} need a CMS permission you do not hold: {$permissions}.}}",
      count: length(refused),
      total: total,
      permissions: permissions
    )
  end

  ## Doing it to many

  @kinds %{
    "run_now" => :run_now,
    "pause" => :pause,
    "resume" => :resume,
    "archive" => :archive,
    "lower_level" => :lower_level,
    "move" => :move
  }

  # A few are changed here and now; more than that are a work in the background (`Bulk`).
  defp change(socket, kind, workflows, params) do
    case many?(workflows) do
      true -> in_background(socket, kind, workflows, params)
      false -> bulk(socket, kind, workflows, params)
    end
  end

  defp many?(workflows), do: length(workflows) > Bulk.at_once()

  defp in_background(socket, kind, workflows, params) do
    ids = Enum.map(workflows, & &1.id)

    case Bulk.start(@kinds[kind], ids, kept(socket, params), socket.assigns.current_user) do
      {:ok, _work} -> BulkBand.load(socket)
      {:error, error} -> Actions.refused(socket, error)
    end
  end

  defp kept(_socket, %LowerManyForm{level: level, reason: reason}),
    do: %{"level" => level, "reason" => reason}

  defp kept(socket, %MoveForm{project_id: id}),
    do: %{"project_id" => id, "project" => project_name(socket, id)}

  defp kept(_socket, params), do: Map.take(params, ["reason"])

  defp project_name(socket, id) do
    project = Enum.find(socket.assigns.choices.projects, &(&1.id == id))
    project && project.name
  end

  defp in_background_sentence(workflows) do
    case many?(workflows) do
      true -> " " <> gettext("It is done in the background, so you can leave this page.")
      false -> ""
    end
  end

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
      Words.changed(:run_now, started) <>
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
    done = Actions.each(socket, active, :pause)

    socket
    |> ran("pause", length(workflows), length(done))
    |> told(:pause, done, Actions.before(socket, workflows, done, :paused))
  end

  defp bulk(socket, "resume", workflows, _params) do
    {drafts, others} = Enum.split_with(workflows, &(&1.state == :draft))
    paused = Enum.filter(others, &(&1.state == :paused))
    done = Actions.each(socket, paused, :resume)

    skipped =
      drafts_skipped(length(drafts)) <> Actions.before(socket, workflows, done, :active)

    socket
    |> ran("resume", length(workflows), length(done))
    |> told(:resume, done, skipped)
  end

  defp bulk(socket, "archive", workflows, %{"reason" => reason}) do
    done = Actions.each(socket, workflows, :archive, %{reason: reason})

    socket
    |> ran("archive", length(workflows), length(done))
    |> told(:archive, done, Actions.before(socket, workflows, done, :archived))
  end

  defp bulk(socket, "lower_level", workflows, %LowerManyForm{level: level, reason: reason}) do
    lower = Enum.filter(workflows, &(&1.level > level))

    done = Actions.each(socket, lower, :lower_level, %{level: level, reason: reason})

    text = Words.changed(:lower_level, length(workflows), %{"level" => level})

    socket
    |> ran("lower_level", length(workflows), length(done))
    |> Toast.push(:ok, text)
  end

  defp bulk(socket, "move", workflows, %MoveForm{project_id: project_id}) do
    done = Actions.each(socket, workflows, :move, %{project_id: project_id})

    text = Words.changed(:move, length(done), %{"project" => project_name(socket, project_id)})

    socket
    |> ran("move", length(workflows), length(done))
    |> Toast.push(:ok, text)
  end

  defp bulk(socket, _kind, _workflows, _params), do: socket

  # What a bulk move did, then what it left as it was; Undo holds only what it changed.
  defp told(socket, _kind, [], left),
    do: Toast.push(socket, :info, gettext("Nothing was changed.") <> left)

  defp told(socket, kind, done, left) do
    text = Words.changed(kind, length(done)) <> left
    Toast.push(socket, :ok, text, undo: {Bulk.undo_kind(kind), done})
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
    do:
      " " <>
        gettext(
          ".input {$count :number}\n.match $count\none {{1 was skipped: paused or a draft.}}\n* {{{$count} were skipped: paused or a draft.}}",
          count: count
        )

  defp failed_runs(0), do: ""

  defp failed_runs(count),
    do:
      " " <>
        gettext(
          ".input {$count :number}\n.match $count\none {{1 could not start: open it to see why.}}\n* {{{$count} could not start: open them to see why.}}",
          count: count
        )

  defp drafts_skipped(0), do: ""

  defp drafts_skipped(count),
    do:
      " " <>
        gettext(
          ".input {$count :number}\n.match $count\none {{1 draft was skipped: a draft is published from its own page.}}\n* {{{$count} drafts were skipped: a draft is published from its own page.}}",
          count: count
        )

  # Sent from an element that holds no rows: the browser keeps the element an event is sent from
  # as it was until the answer comes, and rows that left meanwhile would be put back.
  defp unpick(socket),
    do: Helpers.exec_js(socket, @unpick, JS.push("clear_selection", target: "##{@table}"))

  ## The filters on a phone

  @more_filters ~w(project owner level trigger version)

  attr(:params, :map, required: true)
  slot(:inner_block, required: true)

  # A phone shows the search and the state chips; the other filters open under one button, which
  # says how many of them are on (board "Mobile"). Wider they stand in the row as before.
  defp more_filters(assigns) do
    on = assigns.params |> Map.take(@more_filters) |> Enum.count(&(not blank?(&1)))
    assigns = assign(assigns, :on, on)

    ~H"""
    <button
      type="button"
      id="workflows-more-filters-toggle"
      phx-click={
        JS.toggle_class("max-[640px]:hidden", to: "#workflows-more-filters")
        |> JS.toggle_attribute({"aria-expanded", "true", "false"})
      }
      aria-expanded="false"
      aria-controls="workflows-more-filters"
      class="hidden h-11 cursor-pointer items-center justify-between gap-2 rounded-[11px] border border-[#ecebe6] bg-white px-3.5 text-[13px] font-bold text-[#3a382f] max-[640px]:flex"
      data-testid="workflows-more-filters"
    >
      {gettext("More filters")}
      <span
        :if={@on > 0}
        class="flex h-5 min-w-5 items-center justify-center rounded-full bg-[#f2f1fc] px-1.5 text-[11px] font-extrabold text-[#4f4bcc]"
        data-testid="workflows-more-filters-on"
      >
        {Localized.number(@on)}
      </span>
    </button>
    <div id="workflows-more-filters" class="contents max-[640px]:hidden [&>div>div]:min-w-0">
      {render_slot(@inner_block)}
    </div>
    """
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
          &%{
            id: &1.id,
            label: Pickers.seen_project(&1, %{current_user: user}),
            name: Pickers.project_name(&1),
            site_id: &1.site_id
          }
        ),
      loaded?: true,
      counts: Map.new(projects, &{&1.id, &1.active_workflow_count})
    }
  end

  # What the New workflow form offers on the site it works in: whether the site has a project the
  # person may make a workflow in (else it names a new one), and whether they may make one. A site
  # admin's form knows its site at once; a master's once a site is picked in it.
  defp new_defaults(user, site_id, filtered \\ nil) do
    base = %{
      new_project: Project.default_name(),
      owner_id: user.id,
      answered_by: [user.id]
    }

    case site_id do
      nil -> Map.put(base, :gallery, Pickers.gallery(user, nil))
      site_id -> Map.merge(base, site_defaults(user, site_id, filtered))
    end
  end

  # Read each time the form opens and each time a master picks a site, so a project made since
  # (by the first workflow, or on the Projects page) is picked, never named again as a new one.
  # A list that shows one project offers that one first.
  defp site_defaults(user, site_id, filtered) do
    project =
      (filtered && Pickers.default_project(user, site_id, [filtered])) ||
        Pickers.default_project(user, site_id)

    first? = project == nil and not Project.any?(site_id)

    %{
      new_project: new_project(user, project != nil or first?),
      site_id: site_id,
      gallery: Pickers.gallery(user, site_id),
      has_project: project != nil,
      project_id: project && project.id,
      first_project: first?,
      may_make_project: Own.may_make?(user, site_id)
    }
  end

  defp filtered(%{assigns: %{params: params}}), do: Params.uuid(params["project"])
  defp filtered(_before_the_address), do: nil

  # The site has projects, and none is theirs: one more "General" could not be told from the first.
  defp new_project(_user, true), do: Project.default_name()

  defp new_project(user, false),
    do: "#{Project.default_name()} (#{user |> People.display() |> String.slice(0, 40)})"

  defp fresh_defaults(%{assigns: %{current_user: user, new_defaults: was}} = socket) do
    defaults = new_defaults(user, was[:site_id] || user.site_id, filtered(socket))
    assign(socket, :new_defaults, Map.put(defaults, :drafter, Drafter.ready(was[:site_id])))
  end

  defp rows({:ok, rows}), do: rows
  defp rows({:error, _error}), do: []

  defp bulk_title(%{kind: "lower_level", workflows: workflows}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Lower the level of 1 workflow}}\n* {{Lower the level of {$count} workflows}}",
        count: length(workflows)
      )

  defp bulk_title(%{kind: "move", workflows: workflows}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Move 1 workflow to a project}}\n* {{Move {$count} workflows to a project}}",
        count: length(workflows)
      )

  defp bulk_title(_picked), do: nil

  defp bulk_sub(%{kind: "lower_level", workflows: workflows}),
    do:
      gettext("Lowering is instant. Going up again takes good runs and a person's yes.") <>
        in_background_sentence(workflows)

  defp bulk_sub(%{kind: "move", workflows: workflows}),
    do:
      gettext("The project decides who may see, run and change them.") <>
        in_background_sentence(workflows)

  defp bulk_sub(_picked), do: nil

  @doc false
  def new_form_id(assigns), do: "new-workflow-form-#{assigns.form_round}"

  # The field the New workflow window opens on when the address picked how to start. Without one
  # the window focuses its first control, the choice "From a template".
  @doc false
  def start_focus(%{start_with: "empty"}), do: :name
  def start_focus(%{start_with: "describe"}), do: :wish
  def start_focus(_defaults), do: nil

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
            {gettext("Level {$level}", level: level) <> " · " <> Design.level(level).rule, level}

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

  @doc false
  def some_workflow?(%{loaded?: true, counts: counts}), do: Enum.sum(Map.values(counts)) > 0
  def some_workflow?(_choices), do: false

  @doc """
  Whether the person may make a workflow here: a project of theirs takes one, or they may make a
  project. A master who has picked no site may, on the site they pick in the form.
  """
  def may_make?(%{new_defaults: %{has_project: false, may_make_project: false}}), do: false
  def may_make?(_assigns), do: true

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
  def run_defaults(workflow, sandbox?), do: Actions.run_defaults(workflow, sandbox?)

  @doc false
  def run_note(level), do: Actions.run_note(level)

  @doc false
  def table_id, do: @table

  @doc false
  def unpick_id, do: @unpick
end
