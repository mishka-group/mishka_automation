# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Runs.Show do
  @moduledoc """
  One run's page (#57) at `/admin/dashboard/automation/runs/:id`, the step and the tab of its
  record in the address (`?step=`, `?tab=`; `?follow=newest` while it follows the newest run of
  its workflow). A run the person may not read, or none, is "not here".

  The page is thin: the run, its workflow, version, site, step runs and open card are one read
  (`MishkaAutomationWeb.Run.Page.read/2`), worked out into the lane, the record and the panel
  without another query; it draws with `MishkaAutomationWeb.Run.Parts` on the core's record frame
  (`MishkaCmsCoreWeb.Live.Admin.RecordPage`). The record's log is a stream of
  `MishkaAutomation.RunEvent` rows of all its step's runs, in order; the journal reads its last nine lines in a
  block of its own (`MishkaCmsCoreWeb.Live.Admin.Panel`, with its skeleton and "Try again").

  What the run and its steps cost (#266) comes with that one read. Two more blocks read on their
  own: "Budget for this run" (`MishkaAutomation.Spend.Page.run_budget/2`), again only when the
  run's cost or its going on changes, and the Cost tab (`MishkaAutomation.Spend.Page.step/5`),
  only while it is open and again only when its step or the run's calls change; "Show more
  calls" reads twenty more. The receipts the CMS kept of its tool steps (#341,
  `MishkaAutomation.Receipts.of/3`) are one query more, only for a run whose steps left some. A tool
  step that ran once for each item counts its items' receipts in one more
  (`MishkaAutomation.Receipts.of_items/3`), while it is the step shown and the CMS keeps receipts.

  ## Parts

  Through `MishkaCmsCoreWeb.Live.Admin.PageParts`, page `automation.run`, every part given the
  context `%{actor:, site_id:, record: run}`:

    * `:tab`: the step record's tabs (ours are `MishkaAutomation.Hooks.RunPage`'s); an unknown
      `tab=` opens the first, and the tab stays when another step is picked;
    * `:fact`: rows after the page's own facts;
    * `:panel`: cards in the right column, under the facts, or, of the area `cost`, under the
      tiles of the Cost tab;
    * `:header_action`: buttons after the page's own, pressed through their `handle`.

  ## Live

  Once connected it follows its run, its step runs, its branches and its lines
  (`MishkaAutomation.Topics.run/1`), its site's cards and runs (another workflow's runs are
  dropped), and its site's workflows, so a rename of the workflow it names (its own, the run that
  started it, the runs it started) shows; another workflow's change is dropped. The site's spend
  (`MishkaAutomation.Topics.spend/1`) moves its amounts as each call is kept; another run's call
  is dropped. So does each agent receipt saved of a step it shows, or of the tool the step shown
  calls for each item (`MishkaAutomation.Topics.events/1`, #341, #359), which the CMS may announce
  after the step ended. A burst of changes reads the run again once (`LivePage.soon/2`), and the
  lines written since the last one it holds (`RunEvent :after_seq`), so a missed or doubled message
  changes nothing. Pause live holds it all; Resume reads once. While it follows the newest run, a run of
  its workflow that starts moves the page to it.

  ## Telemetry

  The actions are the resources': `:cancel`, `:start_from`
  (`[:mishka_cms, :automation_run, :restarted]`), the journal's lines
  (`[:mishka_cms, :automation_journal, :written]`) and the parts asked
  (`[:mishka_cms, :page_parts, :asked]`).
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.runs.show")}}
  )

  on_mount({MishkaAutomationWeb.RecordSite, :run})
  on_mount(MishkaCmsCore.Accounts.AdminSite)

  require Ash.Query

  alias MishkaAutomation.{
    CardClass,
    KnowledgeNote,
    People,
    Receipt,
    Receipts,
    Run,
    RunEvent,
    Scope,
    SiteClock,
    Topics,
    Usage,
    Workflow
  }

  alias MishkaAutomation.Builder.NamedIds
  alias MishkaAutomation.Decisions.{Card, RejectForm}
  alias MishkaAutomation.Decisions.People, as: Answerers
  alias MishkaAutomation.Guard.Said
  alias MishkaAutomation.Resources.Checks.ReceiptReader
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomation.StepType.Recover
  alias MishkaAutomation.Triggers.Gather
  alias MishkaAutomationWeb.Checks.Taught
  alias MishkaAutomationWeb.{Components, Design, RecordSite, UIAdapter}
  alias MishkaAutomationWeb.Decisions.Parts, as: DecisionParts
  alias MishkaAutomationWeb.Decisions.{Press, RejectWindow}
  alias MishkaAutomationWeb.Guard.WordsLine
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Workflows.Index, as: Workflows
  alias MishkaAutomationWeb.Run.{InputOutput, KeptNote, Page, Parts, StepVerdicts, Words}
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Workflow.Actions, as: Starts
  alias MishkaCmsCore.Agent.Receipts, as: CoreReceipts
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, Panel, RecordPage, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.AsyncResult

  @page MishkaAutomation.Events.run_page()
  @run_window "run-window"
  @reject_window "reject-window"
  @events_window "run-events-window"
  @journal 9
  @calls 20
  # The topics the page follows itself (`site_topics/1`, `MishkaAutomation.Topics.run/1`); a
  # broadcast of any other is a tab's own.
  @own_topics ~w(automation:run: automation:step_run: automation:branch: automation:run_event:
                 automation:workflow: automation:version: automation:wait:)

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(
        page_title: gettext("Run"),
        run: nil,
        params: %{},
        lane: [],
        receipts: %{},
        items_receipts: %{},
        verdicts: [],
        verdicts_of: nil,
        taught: [],
        step: nil,
        picked: false,
        tabs: [],
        tab: nil,
        facts: [],
        panels: [],
        cost_panels: [],
        header_parts: [],
        may: %{stop: false, run: false, edit: false},
        answer: %{may?: false, approval?: false, recover?: false, who: nil},
        held_by: nil,
        outside: [],
        stopped_by: nil,
        needs: [],
        last_seq: 0,
        log_of: [],
        log_open?: false,
        journal_of: nil,
        budget: AsyncResult.loading(),
        budget_of: nil,
        cost: AsyncResult.loading(),
        cost_of: nil,
        named: {[], %{}},
        kept_note: nil,
        calls_shown: @calls,
        all: false,
        form_round: 0,
        run_open: false,
        rejecting: nil,
        events_open: false,
        run_sandbox: false,
        run_off: nil,
        run_refusal: nil
      )
      |> Press.guard(nil)
      |> stream_configure(:log, dom_id: &"run-log-#{&1.seq}")
      |> stream(:log, [])
      |> Windows.attach(start_over: :form_round)
      |> Leave.attach(params: ["tab"])
      |> Press.attach(& &1.rejecting)
      |> Toast.attach()
      |> MishkaAutomationWeb.Live.follow(&site_topics/1)

    {:ok, new_socket}
  end

  defp site_topics(site_id),
    do:
      Topics.cards(site_id) ++
        Topics.runs(site_id) ++
        Topics.workflows(site_id) ++
        Topics.spend(site_id) ++ Topics.events(site_id) ++ Topics.knowledge_notes(site_id)

  @impl true
  def handle_params(%{"id" => id} = params, _uri, socket) do
    new_socket =
      socket
      |> assign(:params, Map.take(params, ["step", "tab", "follow"]))
      |> assign(:all, false)
      |> load(id)

    {:noreply, new_socket}
  end

  defp load(socket, id) do
    case Page.read(id, socket.assigns.current_user) do
      {:ok, run} -> socket |> put_run(run) |> follow_run(run) |> moved_on(run)
      {:error, :not_found} -> assign(socket, run: nil, page_title: gettext("Run"))
    end
  end

  defp put_run(socket, run) do
    user = socket.assigns.current_user
    context = %{actor: user, site_id: run.site_id, record: run}
    tabs = PageParts.all(@page, :tab, context)
    receipts = run |> Page.receipt_ids() |> Receipts.of(user, run.site_id)
    lane = run |> Page.lane() |> Page.with_receipts(receipts)
    {step, picked} = Page.record(lane, run, socket.assigns.params["step"])

    {cost_panels, panels} =
      @page |> PageParts.all(:panel, context) |> Enum.split_with(&(&1.area == "cost"))

    socket
    |> assign(
      page_title: gettext("Run {$number}", number: Words.number(run)),
      # The back arrow of the core's top bar on a phone: a run goes back to its workflow (#78).
      topbar_back: %{
        label: run.workflow.name,
        path: MishkaAutomationWeb.Routes.workflow_path(run.workflow_id)
      },
      run: run,
      zone: RunList.zone(run.site_id),
      context: context,
      lane: lane,
      receipts: receipts,
      items_receipts: items_receipts(run, step, user),
      step: step,
      picked: picked,
      tabs: tabs,
      tab: RecordPage.tab(tabs, socket.assigns.params),
      facts: PageParts.all(@page, :fact, context),
      panels: panels,
      cost_panels: cost_panels,
      header_parts: PageParts.all(@page, :header_action, context),
      may: may(run, user),
      answer: Page.answer(run, user),
      held_by: Page.held_by(run, user),
      outside: Page.outside(run),
      stopped_by: Page.stopped_by(run, user),
      needs: MishkaAutomationWeb.Needs.of_run(run, user),
      read_notes: read_notes(run, user, lane),
      kept_note: KeptNote.read(step, run.site_id, user)
    )
    |> read_log(step)
    |> read_journal(run)
    |> read_budget(run)
    |> read_cost(run, step)
    |> read_named(run, step)
    |> read_verdicts(run, step)
    |> read_taught(run, step)
  end

  defp items_receipts(run, step, user) do
    with tool when is_binary(tool) <- Page.items_tool(run, step),
         true <- CoreReceipts.on?() and ReceiptReader.reads?(user) do
      Receipts.of_items(run, step.id, user)
    else
      _none -> %{}
    end
  end

  # What the checks of the shown step said: read when the step has some and its attempts changed.
  defp read_verdicts(%{assigns: %{verdicts_of: before}} = socket, run, %{id: id} = step) do
    seen = {run.id, id, step.step_run && step.step_run.id, step.state}

    case seen do
      ^before ->
        socket

      _changed ->
        read = StepVerdicts.read(run, definition(run, step), socket.assigns.current_user)
        assign(socket, verdicts: read, verdicts_of: seen)
    end
  end

  defp read_verdicts(socket, _run, _step), do: assign(socket, verdicts: [], verdicts_of: nil)

  # What the repairs of the shown step led to, once its run is over: a step read once repaired nothing.
  defp read_taught(%{assigns: %{verdicts: [_last, _before | _more]}} = socket, run, %{id: id})
       when run.state in [:succeeded, :failed] and not run.sandbox,
       do:
         assign(
           socket,
           :taught,
           Taught.read(%{run_id: run.id, step_id: id}, socket.assigns.current_user)
         )

  defp read_taught(socket, _run, _step), do: assign(socket, :taught, [])

  # The names of the people the step's settings ask, or that what it received and handed on names,
  # read while its Config or its Input and output tab is open, once for the same people.
  defp read_named(
         %{assigns: %{tab: %{key: "config"}}} = socket,
         run,
         %{id: _id} = step
       ) do
    settings = definition(run, step)["settings"] || %{}
    named(socket, Answerers.named_ids(%{asked: settings["answered_by"]}), false)
  end

  defp read_named(%{assigns: %{tab: %{key: "io"}}} = socket, _run, %{step_run: step_run}),
    do: named(socket, InputOutput.people(step_run), true)

  defp read_named(socket, _run, _step), do: socket

  defp named(%{assigns: %{named: {ids, _names}}} = socket, ids, _gone?), do: socket

  defp named(socket, ids, gone?) do
    gone = if gone?, do: Map.new(ids, &{&1, %{id: &1, name: NamedIds.gone(:person)}}), else: %{}
    names = Map.merge(gone, People.by_id(ids, socket.assigns.current_user))
    assign(socket, :named, {ids, names})
  end

  defp definition(run, step), do: Enum.find(Page.steps(run), &(&1["id"] == step.id))

  defp may(%{workflow: workflow}, user) do
    %{
      stop:
        WorkflowParts.may?(workflow, user, :publisher) or
          (is_binary(workflow.owner_id) and workflow.owner_id == user.id),
      run: WorkflowParts.may?(workflow, user, :runner),
      edit: WorkflowParts.may?(workflow, user, :editor)
    }
  end

  # The log of the step the record shows, over all its step runs (its tries, and what it did before
  # and after a wait), read again when it has another step run, and when the person comes back to
  # the Log tab: its lines are a stream, and another tab takes them off the page.
  defp read_log(%{assigns: %{log_of: held, log_open?: open?, tab: tab}} = socket, step) do
    case {step_run_ids(step), open?, log?(tab)} do
      {[], _open?, _now?} -> socket |> assign(:log_of, []) |> stream(:log, [], reset: true)
      {^held, false, true} -> log_read(socket, held)
      {^held, _open?, now?} -> assign(socket, :log_open?, now?)
      {ids, _open?, _now?} -> log_read(socket, ids)
    end
  end

  defp step_run_ids(%{attempts: [_one | _more] = attempts}), do: Enum.map(attempts, & &1.id)
  defp step_run_ids(%{step_run: %{id: id}}), do: [id]
  defp step_run_ids(_step), do: []

  defp log?(tab), do: match?(%{key: "log"}, tab)

  defp log_read(socket, ids) do
    lines =
      RunEvent
      |> Ash.Query.for_read(:of_step_runs, %{step_run_ids: ids}, opts(socket))
      |> Ash.read!()
      |> People.named_lines(socket.assigns.current_user)

    socket
    |> assign(log_of: ids, log_open?: log?(socket.assigns.tab))
    |> stream(:log, lines, reset: true)
    |> first_seen(lines)
  end

  # Only the first read sets where the live lines start from; later ones come from `lines_since/1`,
  # so a log read for another step never skips a journal line written before it.
  defp first_seen(%{assigns: %{last_seq: 0}} = socket, lines), do: seen(socket, lines)
  defp first_seen(socket, _lines), do: socket

  defp read_journal(%{assigns: %{journal_of: id}} = socket, %{id: id}), do: socket

  defp read_journal(socket, run) do
    actor = socket.assigns.current_user

    socket
    |> assign(:journal_of, run.id)
    |> Panel.read(:journal, fn -> journal(run, actor) end)
  end

  # Its tightest budget, read again only when the run spent or ended.
  defp read_budget(socket, run) do
    key = {run.id, run.cost, is_nil(run.finished_at)}

    case socket.assigns.budget_of do
      ^key ->
        socket

      _before ->
        actor = socket.assigns.current_user

        socket
        |> assign(:budget_of, key)
        |> Panel.read(:budget, fn -> SpendPage.run_budget(run, actor) end)
    end
  end

  # The Cost tab of the step the record shows, read while it is open, and again only when its step
  # moved, the run called again or more calls are asked. Another step starts from its skeleton.
  defp read_cost(%{assigns: %{tab: %{key: "cost"}}} = socket, run, %{id: step_id} = step) do
    %{current_user: actor, cost_of: before} = socket.assigns
    shown = calls_shown(socket, before, {run.id, step_id})
    key = {{run.id, step_id}, {run.model_calls, run.cost, step.state, shown}}

    case before do
      ^key ->
        socket

      _changed ->
        socket
        |> assign(:cost_of, key)
        |> started_over(before, {run.id, step_id})
        |> Panel.read(:cost, fn -> SpendPage.step(run, step_id, step.type, actor, shown) end)
    end
  end

  defp read_cost(socket, _run, _step), do: socket

  defp calls_shown(socket, {of, _seen}, of), do: socket.assigns.calls_shown
  defp calls_shown(_socket, _before, _of), do: @calls

  defp started_over(socket, {of, _seen}, of), do: socket

  defp started_over(socket, _before, _of),
    do: assign(socket, cost: AsyncResult.loading(), calls_shown: @calls)

  @doc "The last nine lines of `run`'s journal, oldest first, as `actor` reads them."
  @spec journal(Run.t(), map()) :: {:ok, [RunEvent.t()]} | {:error, term()}
  def journal(run, actor) do
    read =
      RunEvent
      |> Ash.Query.sort(seq: :desc)
      |> Ash.Query.for_read(:journal, %{run_id: run.id}, actor: actor, tenant: run.site_id)
      |> Ash.Query.limit(@journal)
      |> Ash.read()

    case read do
      {:ok, lines} -> {:ok, lines |> Enum.reverse() |> People.named_lines(actor)}
      error -> error
    end
  end

  defp seen(socket, lines) do
    seq = Enum.reduce(lines, socket.assigns.last_seq, &max(&1.seq, &2))
    assign(socket, :last_seq, seq)
  end

  # The page follows its run's topics once per run, after it connects.
  defp follow_run(socket, run) do
    case {socket.assigns[:followed], connected?(socket)} do
      {id, _connected} when id == run.id ->
        socket

      {_other, true} ->
        Enum.each(Topics.run(run.id), &Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, &1))
        assign(socket, :followed, run.id)

      {_other, false} ->
        socket
    end
  end

  # While it follows the newest run, a newer run of the workflow moves the page to it.
  defp moved_on(%{assigns: %{params: %{"follow" => "newest"} = params}} = socket, %{
         newest_id: id
       })
       when is_binary(id),
       do: push_patch(socket, to: Page.path(id, Map.delete(params, "step")))

  defp moved_on(socket, _run), do: socket

  defp opts(%{assigns: %{run: run, current_user: user}}), do: [actor: user, tenant: run.site_id]

  ## Live

  @impl true
  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %{data: %Receipt{receipt_id: id} = receipt}} = message,
        %{assigns: %{run: %Run{} = run, step: step}} = socket
      ) do
    case id in Page.receipt_ids(run) or receipt.operation == Page.items_tool(run, step) do
      true -> {:noreply, LivePage.heard_row(socket, message, %{}, &refresh/1)}
      false -> to_tab(message, socket)
    end
  end

  # A note of the site changed: this page's when the shown step kept it.
  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %{data: %KnowledgeNote{id: id}}} = message,
        socket
      ) do
    case KeptNote.id(socket.assigns.step) do
      ^id -> {:noreply, LivePage.heard_row(socket, message, %{}, &refresh/1)}
      _another -> {:noreply, socket}
    end
  end

  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket) do
    case {own_topic?(message), ours?(message, socket.assigns.run)} do
      {false, _ours} -> to_tab(message, socket)
      {true, true} -> {:noreply, LivePage.heard_row(socket, message, %{}, &refresh/1)}
      {true, false} -> {:noreply, socket}
    end
  end

  def handle_info({:form_saved, :create, %Run{} = run}, socket) do
    name = socket.assigns.run.workflow.name

    text =
      case run.sandbox do
        true -> gettext("A sandbox run of \"{$name}\" started.", name: name)
        false -> gettext("A run of \"{$name}\" started.", name: name)
      end

    new_socket =
      socket
      |> Windows.close(@run_window)
      |> assign(:run_open, false)
      |> Toast.push(:ok, text)
      |> push_navigate(to: MishkaAutomationWeb.Routes.run_path(run.id))

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %RejectForm{kept: card}}, socket) do
    new_socket =
      socket
      |> Windows.close(@reject_window)
      |> assign(:rejecting, nil)
      |> Toast.push(:ok, Card.answered_text(card, :rejected))
      |> refresh()

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, RejectForm}, socket),
    do: {:noreply, socket |> Windows.close(@reject_window) |> assign(:rejecting, nil)}

  def handle_info({:card_guard_over, id}, socket), do: {:noreply, Press.over(socket, id)}

  def handle_info({:form_cancelled, Run}, socket),
    do: {:noreply, socket |> Windows.close(@run_window) |> assign(:run_open, false)}

  def handle_info(message, socket), do: to_tab(message, socket)

  # A message of a topic a tab follows itself (an agent's turns, `MishkaAutomation.Topics.agent/1`),
  # handed to the open tab when it is a LiveComponent; any other is dropped.
  defp to_tab(message, %{assigns: %{tab: %{component: tab, key: key}}} = socket)
       when tab != nil do
    send_update(tab, id: "run-tab-" <> key, heard: message)
    {:noreply, socket}
  end

  defp to_tab(_message, socket), do: {:noreply, socket}

  # A site's spend has a topic of its own (`Topics.spend/1`), whose message is a call that was kept.
  defp own_topic?(%{payload: %{data: %Usage{}}}), do: true
  defp own_topic?(%{topic: topic}), do: String.starts_with?(topic, @own_topics)

  # A run of another workflow of the site, and a call of another run, are not this page's.
  defp ours?(_message, nil), do: false
  defp ours?(%{payload: %{data: %Run{workflow_id: id}}}, %{workflow_id: id}), do: true
  defp ours?(%{payload: %{data: %Run{}}}, _run), do: false
  defp ours?(%{payload: %{data: %Usage{run_id: id}}}, run), do: id == run.id
  defp ours?(%{payload: %{data: %Workflow{id: id}}}, run), do: id in named_workflows(run)
  defp ours?(_message, _run), do: true

  # The workflows the page names: the run's, the run that started it and the runs it started.
  defp named_workflows(run) do
    parent = if is_struct(run.parent_run, Run), do: [run.parent_run.workflow_id], else: []

    children =
      if is_list(run.child_runs), do: Enum.map(run.child_runs, & &1.workflow_id), else: []

    [run.workflow_id | parent ++ children]
  end

  @doc false
  def refresh(%{assigns: %{run: %Run{id: id} = run}} = socket) do
    socket
    |> load(id)
    |> guard_next(Page.card(run))
    |> lines_since()
  end

  def refresh(socket), do: socket

  # The run's next step may ask where the answered one asked: nobody pressed for that card, so it
  # is guarded for a moment (`Press`).
  defp guard_next(%{assigns: %{run: run}} = socket, before) do
    case {run && Page.card(run), before} do
      {nil, _before} ->
        socket

      {%{id: id}, %{id: id}} ->
        socket

      {%{id: id}, _other_or_none} ->
        Press.over_soon(self(), id)
        Press.guard(socket, id)
    end
  end

  # The lines written since the last one the page holds: the record's log grows, the journal keeps
  # its last nine.
  defp lines_since(%{assigns: %{run: %Run{} = run, last_seq: seq}} = socket) do
    lines =
      RunEvent
      |> Ash.Query.for_read(:after_seq, %{run_id: run.id, seq: seq}, opts(socket))
      |> Ash.read!()
      |> People.named_lines(socket.assigns.current_user)

    told = Enum.filter(lines, &RunEvent.journal?/1)

    socket
    |> seen(lines)
    |> grow_log(lines)
    |> grow_journal(told)
  end

  defp lines_since(socket), do: socket

  defp grow_log(%{assigns: %{log_of: ids}} = socket, lines) do
    lines
    |> Enum.filter(&(&1.step_run_id in ids))
    |> Enum.reduce(socket, &stream_insert(&2, :log, &1))
  end

  defp grow_journal(socket, []), do: socket

  defp grow_journal(%{assigns: %{journal: %AsyncResult{ok?: true, result: held}}} = socket, lines) do
    grown =
      (held ++ lines)
      |> Enum.uniq_by(& &1.seq)
      |> Enum.take(-@journal)

    assign(socket, :journal, AsyncResult.ok(socket.assigns.journal, grown))
  end

  defp grow_journal(socket, _lines), do: socket

  ## What the person presses

  @impl true
  def handle_event("pick_step", %{"step" => step}, socket),
    do: {:noreply, patch(socket, %{"step" => step})}

  def handle_event("more_calls", _params, %{assigns: %{run: %Run{} = run, step: step}} = socket) do
    new_socket =
      socket
      |> update(:calls_shown, &(&1 + @calls))
      |> read_cost(run, step)

    {:noreply, new_socket}
  end

  def handle_event("follow_step", _params, socket),
    do: {:noreply, patch(socket, %{"step" => nil})}

  def handle_event("show_all", _params, socket), do: {:noreply, assign(socket, :all, true)}

  def handle_event("follow_newest", _params, %{assigns: %{run: run, params: params}} = socket) do
    to = Page.path(run.newest_id || run.id, %{"follow" => "newest", "tab" => params["tab"]})

    new_socket =
      socket
      |> Toast.push(:info, gettext("Following the newest run of this workflow."))
      |> push_patch(to: to)

    {:noreply, new_socket}
  end

  def handle_event("stay", _params, %{assigns: %{run: run}} = socket) do
    text =
      gettext("Staying on run {$number}. Newer runs are not shown here.",
        number: Words.number(run)
      )

    new_socket =
      socket
      |> Toast.push(:info, text)
      |> patch(%{"follow" => nil})

    {:noreply, new_socket}
  end

  def handle_event("stop", _params, %{assigns: %{run: run}} = socket) do
    confirm = [
      title: gettext("Stop run {$number}?", number: Words.number(run)),
      body: Parts.stop_text(run),
      tone: :danger,
      confirm_label: gettext("Stop the run"),
      reason: [
        label: gettext("Why (kept with the run)"),
        placeholder: gettext("It was started with the wrong link")
      ]
    ]

    {:noreply, Ask.ask(socket, confirm, run, "do_stop")}
  end

  def handle_event("do_stop", params, %{assigns: %{run: run}} = socket) do
    args =
      case String.trim(params["reason"] || "") do
        "" -> %{}
        reason -> %{reason: reason}
      end

    new_socket =
      case Scope.update(run, :cancel, args, socket.assigns.current_user) do
        {:ok, stopped} ->
          socket
          |> Toast.push(:ok, gettext("Run {$number} was stopped.", number: Words.number(stopped)))
          |> patch(%{"follow" => nil})

        {:error, error} ->
          refused(socket, error)
      end

    {:noreply, new_socket}
  end

  def handle_event("let_begin", _params, %{assigns: %{run: run}} = socket) do
    toast =
      case Scope.update(run, :let_begin, socket.assigns.current_user) do
        {:ok, _run} -> {:ok, gettext("It begins in its turn now.")}
        {:error, %Ash.Error.Invalid{}} -> {:warn, gettext("It does not wait any more.")}
        {:error, _refused} -> {:error, gettext("You may not let this run begin.")}
      end

    {kind, text} = toast
    {:noreply, socket |> Toast.push(kind, text) |> refresh()}
  end

  def handle_event("run_again", params, %{assigns: %{run: run}} = socket) do
    refusal =
      Starts.start_refusal(
        run.workflow,
        socket.assigns.current_user
      )

    new_socket =
      socket
      |> assign(
        run_open: true,
        run_sandbox: params["sandbox"] == "true" or refusal != nil,
        run_off: Starts.off_note(run.workflow, socket.assigns.current_user),
        run_refusal: refusal
      )
      |> update(:form_round, &(&1 + 1))
      |> Windows.open(@run_window)

    {:noreply, new_socket}
  end

  def handle_event("events", _params, socket),
    do: {:noreply, socket |> assign(:events_open, true) |> Windows.open(@events_window)}

  def handle_event("restart", _params, %{assigns: %{run: run, lane: lane}} = socket) do
    new_socket =
      case Enum.find(lane, &(&1.id == run.current_step_id)) do
        nil ->
          Toast.push(
            socket,
            :info,
            gettext(
              "This run stands at no step of its workflow now, so there is none to start from."
            )
          )

        step ->
          ask_restart(socket, run, step, Page.done_before(lane, step))
      end

    {:noreply, new_socket}
  end

  def handle_event("do_restart", _params, %{assigns: %{run: run, lane: lane}} = socket) do
    step = Enum.find(lane, &(&1.id == run.current_step_id))
    name = (step && step.name) || run.current_step_id

    new_socket =
      case Scope.create(
             Run,
             :start_from,
             %{run_id: run.id},
             socket.assigns.current_user,
             run.site_id
           ) do
        {:ok, again} ->
          socket
          |> Toast.push(:ok, gettext("A new run started from \"{$step}\".", step: name))
          |> push_navigate(to: MishkaAutomationWeb.Routes.run_path(again.id))

        {:error, error} ->
          refused(socket, error)
      end

    {:noreply, new_socket}
  end

  def handle_event("approve", params, socket) do
    with_read_card(socket, params, fn card ->
      ask_approve(socket, card, CardClass.fetch(card.card_class).info().confirm)
    end)
  end

  def handle_event("do_approve", params, socket),
    do: with_read_card(socket, params, &answer(socket, &1, %{"answer" => "approved"}))

  def handle_event("reject", params, socket),
    do: with_read_card(socket, params, &open_reject(socket, &1))

  def handle_event("recover", %{"answer" => "stop"} = params, socket) do
    with_read_card(
      socket,
      params,
      &Ask.ask(socket, DecisionParts.stop_question(), &1, "do_recover_stop", pressed(&1))
    )
  end

  def handle_event("recover", %{"answer" => way} = params, socket),
    do: with_read_card(socket, params, &recover(socket, &1, way, %{}))

  def handle_event("do_recover_stop", params, socket),
    do: with_read_card(socket, params, &recover(socket, &1, "stop", params))

  def handle_event("part", %{"key" => key} = params, socket),
    do: {:noreply, PageParts.handle(socket.assigns.header_parts, key, socket, params)}

  def handle_event("run_resume", _params, %{assigns: %{run: %Run{} = run}} = socket) do
    new_socket =
      socket
      |> Starts.resume(run.workflow_id)
      |> refresh()

    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # The card an answer was pressed on, only while it is still the one the run asks and what the
  # person read (`Press`); a press on a guarded card does nothing.
  defp with_read_card(%{assigns: %{run: run, guarded: guarded}} = socket, params, fun) do
    card = Page.card(run)

    new_socket =
      cond do
        is_nil(card) or card.id != params["id"] ->
          Toast.push(socket, :warn, gettext("This card was answered already."))

        Press.guarded?(guarded, card) ->
          socket

        Press.read?(card, params["version"]) ->
          fun.(card)

        true ->
          Toast.push(socket, :warn, Press.changed_text())
      end

    {:noreply, new_socket}
  end

  defp pressed(card), do: %{"id" => card.id, "version" => Press.version(card)}

  defp open_reject(socket, card) do
    socket
    |> assign(:rejecting, card)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(@reject_window)
  end

  defp ask_approve(socket, card, nil), do: answer(socket, card, %{"answer" => "approved"})

  defp ask_approve(socket, card, %{title: title, ok: ok}) do
    confirm = [
      title: title,
      body:
        gettext("{$risk} This cannot be taken back from here.",
          risk: (card.decision || %{})["why"] || ""
        ),
      tone: :danger,
      confirm_label: ok
    ]

    Ask.ask(socket, confirm, card, "do_approve", pressed(card))
  end

  # A card is answered as the person, and checked as on Decisions (`Wait :answer`); the run then
  # moves on, stops, takes its path for a rejection or its group counts it, by itself, as the
  # toast says from the card.
  defp answer(socket, card, answer, words \\ nil) do
    case Scope.update(card, :answer, %{answer: answer}, socket.assigns.current_user) do
      {:ok, _answered} ->
        socket
        |> Toast.push(:ok, words || Card.answered_text(card, :approved))
        |> refresh()

      {:error, error} ->
        refused(socket, error)
    end
  end

  # The card of a failed group takes one of its own three ways.
  defp recover(socket, card, way, params) do
    case way in Recover.ways() do
      true ->
        answer(
          socket,
          card,
          DecisionParts.recover_answer(way, params),
          Recover.then_line(way) <> "."
        )

      false ->
        socket
    end
  end

  @doc "The title of the window a card is refused in: it names stopping the run only when it does."
  @spec reject_title(map() | nil) :: String.t() | nil
  def reject_title(nil), do: nil

  def reject_title(%{decision: decision}) do
    case Card.on_reject(decision) do
      {"stop", _to, _rule} -> gettext("Reject and stop this run?")
      _goes_on -> gettext("Reject this step?")
    end
  end

  defp ask_restart(socket, run, step, kept) do
    confirm = [
      title: gettext("Run again from \"{$step}\"?", step: step.name),
      body:
        gettext(
          ".input {$count :number}\n.match $count\none {{A new run starts with the same input. The step before it is not run again: its result is reused.}}\n* {{A new run starts with the same input. The {$count} steps before it are not run again: their results are reused.}}",
          count: kept
        ),
      tone: :info,
      confirm_label: gettext("Start it")
    ]

    Ask.ask(socket, confirm, run, "do_restart")
  end

  defp patch(%{assigns: %{run: run, params: params}} = socket, changes),
    do: push_patch(socket, to: Page.path(run.id, Map.merge(params, changes)))

  defp refused(socket, error),
    do: Toast.push(socket, :error, MishkaGervaz.Errors.extract_error_message(error, Run))

  ## What it draws

  @doc false
  def facts_of(run, user, zone) do
    days = MishkaAutomation.Settings.SiteLimits.journal_days(run.site_id)
    until = Words.local(DateTime.add(run.inserted_at, days * 86_400, :second), zone)

    [
      %{key: "run", label: gettext("Run"), value: Words.number(run)},
      %{
        key: "workflow",
        label: gettext("Workflow"),
        value: run.workflow.name,
        navigate: MishkaAutomationWeb.Routes.workflow_path(run.workflow_id)
      },
      %{key: "version", label: gettext("Version"), value: version(run)},
      %{
        key: "level",
        label: gettext("Level at the start"),
        value: gettext("Level {$n}", n: run.level_at_start)
      },
      %{key: "started_by", label: gettext("Started by"), value: Words.started_by(run)},
      %{key: "trigger", label: gettext("Trigger"), value: trigger(run)},
      why(run),
      gathered(run),
      site(run, user),
      %{
        key: "kept_until",
        label: gettext("Kept until"),
        value:
          gettext("{$date}, {$days} days",
            date: Localized.date(until, :MMMd, time_zone: SiteClock.zone(run)),
            days: days
          )
      },
      restarted(run),
      parent(run)
    ]
    |> Enum.concat(children(run))
    |> Enum.reject(&is_nil/1)
  end

  # How many events the run holds, which opens their list.
  defp gathered(%{gathered: count}) when is_integer(count),
    do: %{key: "events", label: gettext("Its events"), value: Gather.held(count), press: "events"}

  defp gathered(_run), do: nil

  defp site(%{site: %{name: name}}, _user),
    do: %{key: "site", label: gettext("Site"), value: name}

  defp site(_run, _user), do: nil

  # The step types that read Knowledge: Search Knowledge, and a Lua script's `knowledge.search`.
  @reading_types ["knowledge.search", "script.lua"]

  # The notes the run's steps read (`MishkaAutomation.KnowledgeRead`), at most two ids, for "What
  # it read": one query, none for a run with no Knowledge or script step and no step that reads
  # notes before it asks its model.
  defp read_notes(run, user, lane) do
    case Enum.any?(lane, &(&1.type in @reading_types or &1.notes?)) do
      false ->
        []

      true ->
        MishkaAutomation.KnowledgeRead
        |> Ash.Query.filter(run_id == ^run.id and not is_nil(note_id))
        |> Ash.Query.select([:id, :note_id])
        |> Ash.Query.distinct(:note_id)
        |> Ash.Query.limit(2)
        |> Ash.read!(actor: user, tenant: run.site_id)
        |> Enum.map(& &1.note_id)
    end
  end

  @doc false
  def fact_links(run, read_notes \\ []),
    do:
      [
        %{
          key: "trust",
          label: gettext("Level and budget"),
          navigate: MishkaAutomationWeb.Routes.workflow_path(run.workflow_id, "trust")
        },
        %{
          key: "checks",
          label: gettext("Its checks"),
          navigate: MishkaAutomationWeb.Routes.workflow_path(run.workflow_id, "checks")
        },
        read_link(read_notes, run.id)
      ]
      |> Enum.reject(&is_nil/1)

  # "What it read": the one note it read, on the note's "Used by runs" tab, or Knowledge's notes
  # kept to the ones this run read; no link when it read nothing.
  defp read_link([], _run_id), do: nil

  defp read_link([note_id], _run_id),
    do: %{
      key: "read",
      label: gettext("What it read"),
      navigate: MishkaAutomationWeb.Routes.knowledge_note_path(note_id, "runs")
    }

  defp read_link(_notes, run_id),
    do: %{
      key: "read",
      label: gettext("What it read"),
      navigate: MishkaAutomationWeb.Routes.knowledge_path(run: run_id) <> "#notes"
    }

  # A run that its id picked for a version on a share of the runs says so.
  defp version(%{version: %{number: number, share: %{} = share}} = run) do
    case before?(share.inserted_at, run) and not before?(share.finished_at, run) do
      true -> gettext("v{$n}, picked: {$share}% of runs", n: number, share: share.share)
      false -> gettext("v{$n}", n: number)
    end
  end

  defp version(%{version: %{number: number}}), do: gettext("v{$n}", n: number)
  defp version(_run), do: gettext("the draft, in the sandbox")

  defp before?(nil, _run), do: false
  defp before?(at, run), do: DateTime.compare(at, run.inserted_at) == :lt

  defp why(%{reason: reason}) when reason not in [nil, ""],
    do: %{key: "why", label: gettext("Why"), value: reason}

  defp why(_run), do: nil

  defp trigger(%{started_by_kind: :person}), do: gettext("By hand")
  defp trigger(%{started_by_kind: :bot}), do: gettext("A wake of the bot")
  defp trigger(%{started_by_kind: :workflow}), do: gettext("Another workflow")
  defp trigger(%{started_by_kind: :source}), do: gettext("A start of another extension")

  defp trigger(%{started_by_kind: kind}) do
    case Enum.find(Design.trigger_kinds(), &(&1 == kind)) do
      nil -> to_string(kind)
      known -> Design.trigger_option(known)
    end
  end

  defp restarted(%{restarted_from: %Run{id: id} = from}),
    do: %{
      key: "restarted_from",
      label: gettext("Started again from"),
      value: Words.number(from),
      navigate: MishkaAutomationWeb.Routes.run_path(id)
    }

  defp restarted(_run), do: nil

  # The run whose "Run another workflow" step started this one, and the runs this one's started.
  defp parent(%{parent_run: %Run{id: id} = parent}),
    do: %{
      key: "parent_run",
      label: gettext("Started by the run"),
      value:
        gettext("{$run} of {$workflow}",
          run: Words.number(parent),
          workflow: parent.workflow.name
        ),
      navigate: MishkaAutomationWeb.Routes.run_path(id)
    }

  defp parent(_run), do: nil

  defp children(%{child_runs: [_ | _] = children} = run) do
    children
    |> Enum.map(fn child ->
      %{
        key: "child_run_" <> child.id,
        label: gettext("Started the run"),
        value:
          gettext("{$run} of {$workflow}",
            run: Words.number(child),
            workflow: child.workflow.name
          ),
        navigate: MishkaAutomationWeb.Routes.run_path(child.id)
      }
    end)
    |> Enum.concat(more_children(run.child_count - length(children)))
  end

  defp children(_run), do: []

  defp more_children(count) when count > 0,
    do: [
      %{
        key: "child_runs_more",
        label: gettext("Started the run"),
        value:
          gettext(".input {$count :number}\n.match $count\n* {{and {$count} more}}", count: count)
      }
    ]

  defp more_children(_none), do: []

  @doc false
  def builder(%{workflow_id: id}, %{id: step_id, group: group}) do
    case MishkaAutomation.Application.builder?() do
      true -> MishkaAutomationWeb.Routes.builder_path(id, step: step_id, group: group)
      false -> nil
    end
  end

  def builder(_run, _step), do: nil

  @doc false
  def sub(run, zone) do
    version =
      case run.version do
        %{number: number} -> gettext("version {$n}", n: number)
        _draft -> gettext("the draft")
      end

    gettext("{$workflow} · started {$when} by {$who} · {$version} · level {$level} at the start",
      workflow: run.workflow.name,
      when: Words.day_at(run.inserted_at, DateTime.utc_now(), zone),
      who: Words.started_by(run),
      version: version,
      level: run.level_at_start
    )
  end

  @doc false
  def record(assigns) do
    %{
      run: assigns.run,
      step: assigns.step,
      log: assigns.streams.log,
      zone: assigns.zone,
      all: assigns.all,
      cost: assigns.cost,
      cost_panels: assigns.cost_panels,
      definition: definition(assigns.run, assigns.step),
      named: elem(assigns.named, 1),
      config_note:
        gettext(
          "The config this run used: {$version} of the workflow. A later edit does not change what a finished run shows.",
          version: version(assigns.run)
        )
    }
  end

  @doc false
  def run_window, do: @run_window

  @doc false
  def reject_window, do: @reject_window

  @doc false
  def events_window, do: @events_window

  @doc false
  def run_form_id(assigns), do: "run-again-form-#{assigns.form_round}"

  @doc false
  def sandbox_ready(run),
    do: Starts.ready(run.workflow, stand_ins(run, true))

  @doc false
  def run_defaults(run, sandbox?) do
    Starts.run_defaults(
      run.workflow,
      sandbox?,
      run.input,
      stand_ins(run, sandbox?)
    )
  end

  # What the run's own steps answered, as stand-ins of a sandbox run started from it: the steps
  # a person placed (not those the engine made, `__` in their id), each with its outcome and output,
  # leaving out what the sandbox only wrote down, which no real step answered.
  defp stand_ins(%{data: %{"steps" => %{} = steps}}, true) do
    for {id, %{"outcome" => outcome} = step} <- steps,
        not String.contains?(id, "__"),
        not match?(%{"recorded" => true}, step["output"]),
        into: %{},
        do:
          {id, %{"outcome" => outcome, "output" => Map.delete(step["output"] || %{}, "stand_in")}}
  end

  defp stand_ins(_run, _sandbox?), do: %{}

  @doc false
  def run_note(level), do: Workflows.run_note(level)
end
