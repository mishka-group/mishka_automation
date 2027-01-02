# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Workflows.Show do
  @moduledoc """
  One workflow's page (#56) at `/admin/dashboard/automation/workflows/:id`, its tab in the address
  (`?tab=`; on a phone three of them, `MishkaAutomationWeb.Workflow.Parts.tabs/1`): its head (trail, name, state pill, level and version chips, the buttons of its state
  and "More actions"), the one banner of its state, which stays when the tab changes, and its tabs.

  The page is thin. The workflow, its newest run, that run's step records and the card it waits
  on are one read (`MishkaAutomationWeb.Workflow.Page.read/2`); a workflow the person may not
  read, or none, is "not here". What the buttons do is `MishkaAutomationWeb.Workflow.Actions`, the
  same as on the Workflows page; how it draws is `MishkaAutomationWeb.Workflow.Parts`.

  ## Parts

  Everything another extension may add comes through `MishkaCmsCoreWeb.Live.Admin.PageParts`
  for the page `automation.workflow`, ours registered the same way
  (`MishkaAutomation.Hooks.WorkflowPage`):

    * `:tab`: the tabs; an unknown `tab=` opens the first. Each tab reads its own data when it
      opens, and a "Try again" of one of its blocks (`MishkaCmsCoreWeb.Live.Admin.Panel`'s
      `panel_retry`) is handed to the open tab's component as `retry: key`;
    * `:menu_item`: the entries of "More actions", pressed through their `handle`;
    * `:header_action`: buttons after the page's own, pressed through their `handle`;
    * `:banner`: drawn under the state's banner.

  Every part is given the context `%{actor:, site_id:, record: workflow}`. A message the page
  does not handle itself (a tab's gervaz form saved, its Undo, a broadcast it follows) is handed to
  the shown tab as `heard: message`, so a tab LiveComponent answers its own. While the Settings
  tab's form holds changes, changing tab asks "Discard your changes?" first (the core's
  `Windows.attach/2` `inline:` and `RecordPage.tabs/1` `guard`). A tab draws its own window and
  has the page open or close it with `{:workflow_window, :open | :close, id}`
  (`MishkaCmsCoreWeb.Live.Admin.Windows`), so closing one whose form holds changes asks first.

  The Trust tab's request to go up opens the Trust page's own panel
  (`MishkaAutomationWeb.Trust.Decide`): the page attaches it, hands it its `"trust_*"` events, its
  Undo and its check forms, and draws its drawer; an answer reads the page again.

  ## Live

  Once connected it follows its workflow and its versions, its site's runs (another workflow's
  are dropped) and cards, its project (a rename; another project's change is dropped), and its
  newest run with its steps (`MishkaAutomation.Topics`). A setting saved anywhere (the core's
  `setting:updated` and `setting:destroyed`) goes only to the open tab, as `heard:`, so the
  Settings tab reads the site's limits again and no other change reads the page. A burst
  of changes reads the page once (`MishkaCmsCoreWeb.Live.Admin.LivePage.soon/2`): the head, the
  banner and the lane, and the open tab is told (`changed: true`) to read its blocks again. A
  card's time left counts down in the browser (`LivePage.countdown/1`).
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission,
      MishkaAutomationWeb.SidebarMenu.permissions("automation.workflows.show")}}
  )

  on_mount({MishkaAutomationWeb.RecordSite, :workflow})
  on_mount(MishkaCmsCore.Accounts.AdminSite)

  # What only the open tab reads: an area a person set, and its eval suite.
  defguardp is_a_tabs(topic)
            when is_binary(topic) and
                   (binary_part(topic, 0, min(byte_size(topic), 8)) == "setting:" or
                      binary_part(topic, 0, min(byte_size(topic), 16)) == "automation:eval_")

  alias MishkaAutomation.Decisions.RejectForm
  alias MishkaAutomation.Engine.Needs
  alias MishkaAutomation.{Project, Run, Scope, Signal, Topics}
  alias MishkaAutomation.Settings.{StandIns, Switch}
  alias MishkaAutomation.Trust.{ExpiryForm, RecordForm}

  alias MishkaAutomation.Workflow.Page.{
    AskForm,
    LowerForm,
    OwnRuleForm,
    PublishForm,
    RaiseForm,
    SettingsForm
  }

  alias MishkaAutomation.Workflow.{Readable, Trust}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Control.Memory, as: ControlMemory
  alias MishkaAutomationWeb.Meanwhile
  alias MishkaAutomationWeb.Pickers
  alias MishkaAutomationWeb.Template.Origin
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Trust.Decide
  alias MishkaAutomationWeb.Workflow.{Actions, LevelNote, MemoryPanel, Page, Parts, RaiseWindow}
  alias MishkaAutomationWeb.Workflow.RuleWindow
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, RecordPage, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.JS

  @page MishkaAutomation.Events.workflow_page()
  @settings_saved [:update_settings, :master_update_settings]

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(
        page_title: gettext("Workflow"),
        workflow: nil,
        origin: nil,
        tabs: [],
        tab: nil,
        view: nil,
        menu: [],
        header_parts: [],
        banners: [],
        params: %{},
        publish: %{missing: nil},
        note?: false,
        given: %{},
        form_round: 0,
        run_sandbox: false,
        run_input: %{},
        step: nil,
        step_numbers: nil,
        version: nil,
        moving: nil,
        ask: nil,
        raising: nil,
        ruling: nil
      )
      |> Windows.attach(
        start_over: :form_round,
        inline: ["workflow-settings", "memory-cap", "memory-limits"]
      )
      |> Leave.attach(params: ["tab"])
      |> Toast.attach()
      |> Decide.attach(after: &__MODULE__.refresh/1)
      |> MishkaAutomationWeb.Live.tables(
        &MishkaAutomationWeb.Live.none/1,
        &__MODULE__.refresh/1,
        halt: false
      )

    {:ok, new_socket}
  end

  @impl true
  def handle_params(%{"id" => id} = params, _uri, socket) do
    new_socket =
      socket
      |> assign(params: Map.take(params, ["tab", "run"]), view: params["view"])
      |> load(id)

    {:noreply, new_socket}
  end

  defp load(socket, id) do
    case Page.read(id, socket.assigns.current_user) do
      # The workflow a bot runs as is changed on the bot's own page.
      {:ok, %{bot_id: bot_id}} when is_binary(bot_id) ->
        push_navigate(socket, to: MishkaAutomationWeb.Routes.bot_path(bot_id))

      {:ok, workflow} ->
        put_workflow(socket, workflow)

      {:error, _not_here} ->
        assign(socket, workflow: nil, tabs: [], tab: nil)
    end
  end

  # The banner speaks of the workflow's newest runs; the lane and its tabs show the run the address
  # picks (`?run=`), the newest by default.
  defp put_workflow(socket, newest) do
    user = socket.assigns.current_user
    workflow = Page.pick_run(newest, socket.assigns.params["run"], user)
    view = socket.assigns.view
    context = %{actor: user, site_id: workflow.site_id, record: workflow, view: view}
    tabs = PageParts.all(@page, :tab, context)

    socket
    |> follow(workflow)
    |> compared(workflow)
    |> memory(workflow)
    |> origin(workflow, context)
    |> assign(
      page_title: workflow.name,
      workflow: workflow,
      context: context,
      may: may(workflow, user),
      start_off: Actions.off_note(workflow, user),
      start_refusal: Actions.start_refusal(workflow, user),
      banner: Page.banner(newest, user),
      tabs: tabs,
      tab: RecordPage.tab(tabs, socket.assigns.params),
      menu: PageParts.all(@page, :menu_item, context),
      header_parts: PageParts.all(@page, :header_action, context),
      banners: PageParts.all(@page, :banner, context)
    )
  end

  # An open comparison is with what is live now, and of the draft of now.
  defp compared(%{assigns: %{version: %{} = open, workflow: %{} = was}} = socket, now)
       when was.live_version_id != now.live_version_id or was.draft != now.draft do
    id = if open.version, do: open.version.id, else: "draft"
    assign(socket, :version, Page.version(now, id, socket.assigns.current_user))
  end

  defp compared(socket, _now), do: socket

  # A memory workflow's "How it runs" panel gets its numbers, presses and Undo from the Control
  # room's Memory runs part, attached once for its site.
  defp memory(socket, workflow) do
    case MemoryPanel.shown?(workflow) do
      true -> ControlMemory.attach(socket, sites: [workflow.site_id], nodes: false)
      false -> socket
    end
  end

  # "Made from <template>": the template is looked up once, when the workflow's key is not the one
  # already drawn.
  defp origin(%{assigns: %{origin: %{key: key}}} = socket, %{template_key: key}, _context),
    do: socket

  defp origin(socket, workflow, context) do
    metadata = Readable.of(workflow)["metadata"]
    assign(socket, :origin, Origin.read(workflow.template_key, metadata, context))
  end

  # The page follows its workflow and versions, its site's runs and cards, and the steps of the run
  # its lane shows, each topic once (`MishkaAutomation.Topics`).
  defp follow(socket, workflow) do
    run_id = workflow.latest_run && workflow.latest_run.id

    socket
    |> subscribe(:followed, workflow.id, fn ->
      Topics.workflow(workflow.id) ++
        Topics.runs(workflow.site_id) ++
        Topics.cards(workflow.site_id) ++
        Topics.projects(workflow.site_id) ++
        Topics.eval(workflow.site_id) ++ ["setting:updated", "setting:destroyed"]
    end)
    |> subscribe(:followed_run, run_id, fn -> Topics.run(run_id) end)
    |> follow_called(workflow)
  end

  # The workflows its steps run (`MishkaAutomation.WaitReason.Workflow`): one archived or turned on again
  # changes what this one waits for. Each is followed once, also after a publish that no longer runs it.
  defp follow_called(socket, workflow) do
    followed = socket.assigns[:followed_called] || []
    called = for "workflow:" <> id <- Needs.all_of(workflow), uniq: true, do: id

    case {called -- followed, connected?(socket)} do
      {[_one | _more] = new, true} ->
        for id <- new, topic <- Topics.workflow(id), do: listen(topic)
        assign(socket, :followed_called, followed ++ new)

      _none_new ->
        socket
    end
  end

  defp subscribe(socket, _key, nil, _topics), do: socket

  defp subscribe(socket, key, id, topics) do
    case {socket.assigns[key], connected?(socket)} do
      {^id, _connected} ->
        socket

      {_other, true} ->
        Enum.each(topics.(), &listen/1)
        assign(socket, key, id)

      {_other, false} ->
        socket
    end
  end

  defp listen(topic), do: Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)

  # A change of another workflow's run on the site is not this page's. A signal is followed by the
  # Triggers tab for those that started nothing: a started one is heard as its run.
  # A tool of its site was turned off or on, or may run in another way, so its starts may wait now; or
  # Automation itself was, so nothing starts or it may again.
  defp moves_page?(
         %{payload: %{data: %{key: key, site_id: site_id}}},
         %{assigns: %{workflow: %{site_id: own}}}
       ),
       do: key in [Switch.keys().on | StandIns.tool_keys()] and site_id in [nil, own]

  defp moves_page?(_message, _socket), do: false

  defp ours?(%{payload: %{data: %Run{workflow_id: id}}}, %{id: id}), do: true
  defp ours?(%{payload: %{data: %Run{}}}, _workflow), do: false
  defp ours?(%{payload: %{data: %Project{id: id}}}, %{project_id: id}), do: true
  defp ours?(%{payload: %{data: %Project{}}}, _workflow), do: false

  defp ours?(%{payload: %{data: %Signal{workflow_id: id, outcome: outcome}}}, workflow),
    do: id == workflow.id and outcome not in [:started, :queued]

  defp ours?(_message, _workflow), do: true

  @doc false
  def refresh(socket) do
    socket = reload(socket)

    case socket.assigns do
      %{tab: %{component: tab, key: key}} when tab != nil ->
        send_update(tab, id: "workflow-tab-" <> key, changed: true)

      _none ->
        :ok
    end

    socket
  end

  defp may(workflow, user) do
    %{
      run: WorkflowParts.may?(workflow, user, :runner),
      edit: WorkflowParts.may?(workflow, user, :editor),
      publish: WorkflowParts.may?(workflow, user, :publisher)
    }
  end

  defp reload(%{assigns: %{workflow: %{id: id}}} = socket), do: load(socket, id)
  defp reload(socket), do: socket

  ## What the person presses

  @impl true
  def handle_event("trust_" <> _name = event, params, socket),
    do: Decide.handle_event(event, params, socket)

  def handle_event("memory_" <> _rest = event, params, socket),
    do: {:noreply, ControlMemory.event(event, params, socket)}

  def handle_event("run_now", _params, socket), do: {:noreply, open_run(socket, false)}

  def handle_event("run_again", _params, socket),
    do: {:noreply, open_run(socket, false, last_input(socket.assigns.banner))}

  def handle_event("restore", _params, socket) do
    new_socket =
      socket
      |> Actions.restore(socket.assigns.workflow.id)
      |> reload()

    {:noreply, new_socket}
  end

  def handle_event("try", _params, socket),
    do: {:noreply, socket |> Windows.close(Parts.publish_drawer_id()) |> open_run(true)}

  def handle_event("pause", _params, socket),
    do: {:noreply, Actions.ask_pause(socket, socket.assigns.workflow)}

  def handle_event("do_pause", %{"id" => id, "reason" => reason}, socket),
    do: {:noreply, socket |> Actions.pause(id, reason) |> reload()}

  def handle_event(event, _params, socket) when event in ["resume", "run_resume"],
    do: {:noreply, socket |> Actions.resume(socket.assigns.workflow.id) |> reload()}

  def handle_event("do_archive", %{"id" => id, "reason" => reason}, socket),
    do: {:noreply, socket |> Actions.archive(id, reason) |> reload()}

  def handle_event("publish", _params, socket),
    do:
      {:noreply,
       socket |> assign(:note?, true) |> Windows.open(Parts.publish_drawer_id(), :drawer)}

  def handle_event("part", %{"kind" => "menu_item", "key" => key} = params, socket),
    do: {:noreply, socket.assigns.menu |> PageParts.handle(key, socket, params) |> reload()}

  def handle_event("part", %{"kind" => "header_action", "key" => key} = params, socket) do
    new_socket =
      socket.assigns.header_parts
      |> PageParts.handle(key, socket, params)
      |> reload()

    {:noreply, new_socket}
  end

  def handle_event("panel_retry", %{"key" => key}, %{assigns: %{tab: %{component: tab}}} = socket)
      when tab != nil do
    send_update(tab, id: "workflow-tab-" <> socket.assigns.tab.key, retry: key)
    {:noreply, socket}
  end

  def handle_event("open_step", %{"step" => step_id}, socket) do
    new_socket =
      socket
      |> assign(:step, step_id)
      |> assign(
        :step_numbers,
        Page.step_numbers(socket.assigns.workflow, step_id, socket.assigns.current_user)
      )
      |> Windows.open(Parts.step_drawer_id(), :drawer)

    {:noreply, new_socket}
  end

  def handle_event("open_version", %{"id" => id}, socket) do
    new_socket =
      socket
      |> assign(:version, Page.version(socket.assigns.workflow, id, socket.assigns.current_user))
      |> Windows.open(Parts.version_drawer_id(), :drawer)

    {:noreply, new_socket}
  end

  def handle_event("roll_back", %{"id" => id}, socket) do
    case Page.version(socket.assigns.workflow, id, socket.assigns.current_user) do
      %{version: %{number: number}} -> {:noreply, ask_roll_back(socket, id, number)}
      _gone -> {:noreply, Actions.refused(socket, :not_found)}
    end
  end

  def handle_event("do_roll_back", %{"id" => id, "reason" => reason}, socket),
    do: {:noreply, roll_back(socket, id, reason)}

  def handle_event("lower", _params, %{assigns: %{workflow: %{level: 1}}} = socket),
    do: {:noreply, Toast.push(socket, :info, gettext("It is already at level 1, the lowest."))}

  def handle_event("lower", _params, socket) do
    new_socket =
      socket
      |> update(:form_round, &(&1 + 1))
      |> Windows.open(Parts.lower_window_id())

    {:noreply, new_socket}
  end

  def handle_event("raise", _params, %{assigns: %{workflow: workflow}} = socket)
      when workflow != nil do
    {:noreply, open_ask(socket, workflow, Page.evidence(workflow))}
  end

  def handle_event("raise_anyway", _params, %{assigns: %{workflow: workflow}} = socket)
      when workflow != nil do
    {:noreply,
     open_raise(socket, workflow, RaiseWindow.offer(workflow, socket.assigns.current_user))}
  end

  def handle_event("own_rule", _params, %{assigns: %{workflow: workflow, may: may}} = socket)
      when workflow != nil and may.publish do
    new_socket =
      socket
      |> update(:form_round, &(&1 + 1))
      |> assign(:ruling, RuleWindow.opened(workflow, socket.assigns.current_user))
      |> Windows.open(RuleWindow.id())

    {:noreply, new_socket}
  end

  def handle_event("own_rule_site", _params, %{assigns: %{workflow: workflow}} = socket)
      when workflow != nil,
      do: {:noreply, socket |> RuleWindow.use_site(workflow) |> reload()}

  def handle_event("archive", _params, socket),
    do: {:noreply, Actions.ask_archive(socket, socket.assigns.workflow)}

  def handle_event("delete", _params, socket), do: {:noreply, ask_delete(socket)}

  def handle_event("do_delete", _params, socket), do: {:noreply, delete(socket)}

  def handle_event("do_move", _params, socket), do: {:noreply, move(socket)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp ask_delete(%{assigns: %{workflow: workflow}} = socket),
    do: Actions.ask_delete(socket, workflow)

  defp delete(%{assigns: %{workflow: workflow}} = socket) do
    case Actions.delete(socket, workflow,
           navigate: "/admin/dashboard/automation/workflows",
           link_label: gettext("Back to Workflows")
         ) do
      {:ok, deleted} -> assign(deleted, workflow: nil, tabs: [], tab: nil)
      {:error, refused} -> refused
    end
  end

  defp ask_move(%{assigns: %{workflow: workflow}} = socket, values) do
    opts = Actions.opts(socket, workflow)

    case MishkaAutomation.get_project(values["project_id"], opts) do
      {:ok, project} ->
        confirm = [
          title:
            gettext("Move \"{$name}\" to {$project}?",
              name: workflow.name,
              project: Pickers.project_name(project)
            ),
          body:
            gettext(
              "People who have a role only in {$old} lose access to it. Its runs and versions stay.",
              old: Pickers.project_name(workflow.project)
            ),
          tone: :warn,
          confirm_label: gettext("Move and save")
        ]

        socket
        |> assign(:moving, values)
        |> Ask.ask(confirm, workflow, "do_move")

      {:error, error} ->
        Actions.refused(socket, error)
    end
  end

  defp move(%{assigns: %{workflow: workflow, moving: %{} = values}} = socket) do
    actor = socket.assigns.current_user
    opts = Actions.opts(socket, workflow)

    with {:ok, moved} <-
           Scope.update(workflow, :move, %{project_id: values["project_id"]}, actor),
         {:ok, changed} <- SettingsForm.save(moved, values, opts) do
      socket
      |> assign(:moving, nil)
      |> settings_saved(changed)
      |> settings_anew()
    else
      {:error, error} -> socket |> assign(:moving, nil) |> Actions.refused(error)
    end
  end

  defp move(socket), do: socket

  # The toast names the workflow as the save left it, read back by the reload, so a rename shows
  # the new name. On a live workflow it says that who answers its cards waits for a publish.
  defp settings_saved(socket, changed) do
    new_socket = reload(socket)

    new_socket
    |> Toast.push(:ok, saved_words(new_socket.assigns.workflow, changed))
    |> settings_clean()
  end

  defp saved_words(nil, _changed), do: gettext("The settings are saved.")

  defp saved_words(%{name: name} = workflow, changed) do
    case SettingsForm.next_publish?(workflow, changed) do
      true ->
        gettext(
          "The settings of \"{$name}\" are saved. Who answers its cards changes with the next publish.",
          name: name
        )

      false ->
        gettext("The settings of \"{$name}\" are saved.", name: name)
    end
  end

  defp settings_clean(socket) do
    send_update(MishkaAutomationWeb.Workflow.Tabs.Settings,
      id: "workflow-tab-settings",
      dirty: false
    )

    socket
  end

  # A move saves what the form holds after the form stopped its own save (`SettingsForm.before_save/2`),
  # so it does not know that it is saved.
  defp settings_anew(socket) do
    send_update(MishkaAutomationWeb.Workflow.Tabs.Settings,
      id: "workflow-tab-settings",
      anew: true
    )

    socket
  end

  defp ask_roll_back(socket, id, number) do
    confirm = [
      title: gettext("Roll back to v{$n}?", n: number),
      body:
        gettext(
          "The live version becomes a copy of v{$n}, as a new version. Runs that are going now finish on the version they started with.",
          n: number
        ),
      tone: :warn,
      confirm_label: gettext("Roll back"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("The new prompt made drafts too short"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, socket.assigns.workflow, "do_roll_back", %{"id" => id})
  end

  defp roll_back(%{assigns: %{workflow: workflow}} = socket, id, reason) do
    opts = Actions.opts(socket, workflow)

    with %{version: old} <- Page.version(workflow, id, socket.assigns.current_user),
         {:ok, back} <-
           Scope.update(workflow, :restore, %{version_id: id, note: reason}, opts[:actor]) do
      number = Ash.load!(back, [live_version: [:number]], opts).live_version.number

      socket
      |> Toast.push(
        :ok,
        gettext("Rolled back: v{$old} is live again as v{$new}.", old: old.number, new: number)
      )
      |> reload()
    else
      {:error, error} -> Actions.refused(socket, error)
      _gone -> Actions.refused(socket, :not_found)
    end
  end

  defp open_run(socket, sandbox?, input \\ %{})

  defp open_run(%{assigns: %{workflow: workflow}} = socket, sandbox?, input)
       when workflow != nil do
    socket
    |> assign(run_sandbox: sandbox?, run_input: input)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(Parts.run_window_id())
  end

  defp open_run(socket, _sandbox?, _input), do: socket

  # What the run the banner speaks of was started with, for its "Run it again".
  defp last_input(%{run: %{input: %{} = input}}), do: input
  defp last_input(_banner), do: %{}

  # A refused one leaves what the person wrote in the form.
  defp go_live(%{assigns: %{workflow: workflow}} = socket, given) do
    opts = Actions.opts(socket, workflow)
    choice = socket.assigns.publish |> Map.delete(:missing) |> Map.merge(given)

    case Scope.update(workflow, :go_live, choice, opts[:actor]) do
      {:ok, live} ->
        number = Ash.load!(live, [live_version: [:number]], opts).live_version.number

        socket
        |> assign(:given, %{})
        |> Windows.close(Parts.publish_drawer_id())
        |> Toast.push(
          :ok,
          gettext("\"{$name}\" is live as version {$n}.", name: live.name, n: number)
        )
        |> reload()

      {:error, error} ->
        socket |> assign(:given, given) |> Actions.refused(error)
    end
  end

  ## What the forms and the toasts say

  @impl true
  def handle_info({:form_saved, :create, %Run{} = run}, socket) do
    new_socket =
      socket
      |> Windows.close(Parts.run_window_id())
      |> Actions.started(run, socket.assigns.workflow.name)
      |> reload()

    {:noreply, new_socket}
  end

  # What the examples say of the draft, and what the person decided (`MishkaAutomationWeb.Evals.PublishCheck`).
  def handle_info({:publish_choice, choice}, socket),
    do: {:noreply, assign(socket, :publish, choice)}

  def handle_info({:form_saved, :create, %SettingsForm{changed: []}}, socket),
    do: {:noreply, Toast.push(socket, :info, gettext("Nothing changed."))}

  def handle_info({:form_saved, :create, %SettingsForm{changed: changed}}, socket),
    do: {:noreply, settings_saved(socket, changed)}

  def handle_info({:form_saved, :create, %PublishForm{note: note, tell: tell}}, socket),
    do: {:noreply, go_live(socket, %{note: note, tell: tell})}

  def handle_info({:form_saved, :create, %LowerForm{level: level}}, socket) do
    new_socket =
      socket
      |> Windows.close(Parts.lower_window_id())
      |> Toast.push(
        :ok,
        gettext("\"{$name}\" is at level {$n} now.", name: socket.assigns.workflow.name, n: level)
      )
      |> reload()

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, LowerForm}, socket),
    do: {:noreply, Windows.close(socket, Parts.lower_window_id())}

  def handle_info({:form_saved, :create, %AskForm{}}, socket) do
    new_socket =
      socket
      |> Windows.close(Parts.ask_window_id())
      |> assign(:ask, nil)
      |> Toast.push(
        :ok,
        gettext("The request was sent to the person you chose. You hear back in Decisions."),
        navigate: MishkaAutomationWeb.Routes.trust_path(),
        link_label: gettext("See all requests")
      )
      |> refresh()

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, AskForm}, socket),
    do: {:noreply, Windows.close(socket, Parts.ask_window_id())}

  def handle_info({:form_saved, :create, %RaiseForm{} = raised}, socket) do
    new_socket =
      socket
      |> Windows.close(RaiseWindow.id())
      |> assign(:raising, nil)
      |> Toast.push(
        :ok,
        gettext("\"{$name}\" is at level {$n} now, until the end of {$day}.",
          name: socket.assigns.workflow.name,
          n: raised.to,
          day: Localized.date(raised.until, :yMMMd)
        ),
        undo: {:raise_undo, raised.workflow_id},
        ms: Trust.undo_toast_ms()
      )
      |> reload()

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, RaiseForm}, socket),
    do: {:noreply, Windows.close(socket, RaiseWindow.id())}

  def handle_info({:form_saved, :create, %OwnRuleForm{}}, socket) do
    new_socket =
      socket
      |> Windows.close(RuleWindow.id())
      |> assign(:ruling, nil)
      |> Toast.push(
        :ok,
        gettext("\"{$name}\" goes by its own rule now.", name: socket.assigns.workflow.name)
      )
      |> reload()

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, OwnRuleForm}, socket),
    do: {:noreply, Windows.close(socket, RuleWindow.id())}

  def handle_info({:toast_undo, {:raise_undo, id}}, socket),
    do: {:noreply, socket |> RaiseWindow.take_back(id) |> reload()}

  def handle_info({:workflow_settings_move, values}, socket),
    do: {:noreply, ask_move(socket, values)}

  def handle_info({:form_dirty, "workflow-settings" <> _round, dirty?}, socket) do
    send_update(MishkaAutomationWeb.Workflow.Tabs.Settings,
      id: "workflow-tab-settings",
      dirty: dirty?
    )

    {:noreply, socket}
  end

  def handle_info({:workflow_window, :open, id}, socket) when is_binary(id),
    do: {:noreply, Windows.open(socket, id)}

  def handle_info({:workflow_window, :close, id}, socket) when is_binary(id),
    do: {:noreply, Windows.close(socket, id)}

  def handle_info({:form_cancelled, Run}, socket),
    do: {:noreply, Windows.close(socket, Parts.run_window_id())}

  def handle_info({:toast_undo, {:trust_undo, _id}} = message, socket),
    do: decided(message, socket)

  def handle_info({:form_saved, :create, %form{}} = message, socket)
      when form in [RecordForm, ExpiryForm, RejectForm],
      do: decided(message, socket)

  def handle_info({:form_cancelled, form} = message, socket)
      when form in [RecordForm, ExpiryForm, RejectForm],
      do: decided(message, socket)

  def handle_info({:toast_undo, {action, ids}}, socket),
    do: {:noreply, socket |> Actions.undo(action, ids) |> reload()}

  def handle_info(%Phoenix.Socket.Broadcast{topic: topic} = message, socket)
      when is_a_tabs(topic) do
    with %{tab: %{component: tab, key: key}} when tab != nil <- socket.assigns,
         do: send_update(tab, id: "workflow-tab-" <> key, heard: message)

    {:noreply, if(moves_page?(message, socket), do: reload(socket), else: socket)}
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{} = message,
        %{assigns: %{workflow: workflow}} = socket
      )
      when workflow != nil do
    case ours?(message, workflow) do
      true ->
        new_socket =
          socket
          |> Decide.heard(message.payload)
          |> tell_settings(message.payload)
          |> LivePage.heard_row(message, %{}, &__MODULE__.refresh/1)

        {:noreply, new_socket}

      false ->
        {:noreply, socket}
    end
  end

  def handle_info(message, %{assigns: %{tab: %{component: tab, key: key}}} = socket)
      when tab != nil do
    send_update(tab, id: "workflow-tab-" <> key, heard: message)
    {:noreply, socket}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  # An open Settings tab with unsaved words says at once who else saved the settings. A save of this
  # page's own form is no one else's.
  defp tell_settings(%{assigns: %{tab: %{key: "settings"}, workflow: %{id: id}}} = socket, saved) do
    with {:ok, person} <- Meanwhile.saved_by(saved, id, @settings_saved) do
      send_update(MishkaAutomationWeb.Workflow.Tabs.Settings,
        id: "workflow-tab-settings",
        saved_by: person
      )
    end

    socket
  end

  defp tell_settings(socket, _another), do: socket

  defp decided(message, socket) do
    {_halt, new_socket} = Decide.handle_info(message, socket)
    {:noreply, new_socket}
  end

  ## Drawing

  @impl true
  def render(%{workflow: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="workflow-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <RecordPage.not_here
        title={gettext("This workflow is not here")}
        text={gettext("It was deleted, or you may not see it.")}
        back={gettext("Back to Workflows")}
        navigate="/admin/dashboard/automation/workflows"
      />
    </div>
    """
  end

  def render(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="workflow-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <RecordPage.head
        title={@workflow.name}
        title_class={[Components.serif_font(), "[overflow-wrap:anywhere]"]}
        trail={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Workflows"), navigate: "/admin/dashboard/automation/workflows"},
          %{label: @workflow.project.name}
        ]}
      >
        <:pill>
          <Components.site_label :if={@whose} name={@whose} testid="workflow-site" />
          <Components.pill entry={Page.look(@workflow)} testid="workflow-state" />
          <Components.chip testid="workflow-level-chip">
            {gettext("Level {$level}", level: @workflow.level)}
          </Components.chip>
          <Components.chip testid="workflow-version-chip">
            {Page.version_chip(@workflow)}
          </Components.chip>
          <button
            :if={WorkflowParts.unpublished?(@workflow)}
            type="button"
            phx-click="open_version"
            phx-value-id="draft"
            title={gettext("See what is different from the live version")}
            class={[
              "inline-flex cursor-pointer items-center whitespace-nowrap rounded-[7px] border px-2 py-[3px] text-[11px] font-semibold",
              WorkflowParts.unpublished_class()
            ]}
            data-testid="workflow-unpublished"
          >
            {WorkflowParts.unpublished_words()}
          </button>
        </:pill>
        <:sub :if={description(@workflow)}>
          <span class="[overflow-wrap:anywhere]" data-testid="workflow-head-description">
            {description(@workflow)}
          </span>
        </:sub>
        <:actions>
          <MishkaAutomationWeb.Live.switch held={@live_held} />
          <Parts.actions workflow={@workflow} may={@may} refusal={@start_refusal} />
          <Components.action_button
            :for={part <- @header_parts}
            :if={@workflow.state != :archived}
            icon={part.icon}
            phx-click="part"
            phx-value-kind="header_action"
            phx-value-key={part.key}
            data-testid={"workflow-header-#{part.key}"}
          >
            {label(part)}
          </Components.action_button>
          <RecordPage.more
            :if={@menu != [] and @workflow.state != :archived}
            id="workflow-more"
            icon_only
          >
            <button
              :for={part <- @menu}
              type="button"
              role="menuitem"
              phx-click={
                JS.push("part", value: %{kind: "menu_item", key: part.key})
                |> JS.set_attribute({"hidden", "hidden"}, to: "#workflow-more-menu")
              }
              class={part.tone == :danger && "text-[#a23a52]!"}
              data-testid={"workflow-menu-#{part.key}"}
            >
              {label(part)}
            </button>
          </RecordPage.more>
        </:actions>
      </RecordPage.head>
      <LivePage.live_band held={@live_held} testid="page-live-band" />

      <Parts.phone_status workflow={@workflow} user={@current_user} />
      <Components.phone_builder_note :if={@may.edit} />
      <Origin.line origin={@origin} />
      <LevelNote.line workflow={@workflow} />
      <Parts.start_refusal
        :if={@may.run and @workflow.state == :active}
        refusal={@start_refusal}
      />
      <Parts.needs_banner workflow={@workflow} said={Page.needs(@workflow)} />
      <Parts.banner banner={@banner} workflow={@workflow} may={@may} />
      <PageParts.part
        :for={part <- @banners}
        part={part}
        id={"workflow-banner-" <> part.key}
        record={@workflow}
        context={@context}
      />

      <Parts.tabs
        tabs={
          RecordPage.tab_links(
            @tabs,
            @workflow,
            MishkaAutomationWeb.Routes.workflow_path(@workflow.id),
            @params
          )
        }
        tab={@tab && @tab.key}
        view={@view}
        guard={Windows.inline_dirty?(assigns)}
      />
      <PageParts.part
        :if={@tab}
        part={@tab}
        id={"workflow-tab-" <> @tab.key}
        record={@workflow}
        context={@context}
      />

      <Parts.phone_actions workflow={@workflow} may={@may} refusal={@start_refusal} />
      <Parts.run_window
        workflow={@workflow}
        sandbox={@run_sandbox}
        input={@run_input}
        off={@start_off}
        refusal={@start_refusal}
        form_id={"workflow-run-form-#{@form_round}"}
        user={@current_user}
      />
      <Parts.publish_drawer
        :if={@may.publish and Parts.publishable?(@workflow)}
        workflow={@workflow}
        may={@may}
        user={@current_user}
        ready?={@publish.missing == nil}
        note?={@note?}
        given={@given}
        round={@form_round}
      />
      <Parts.lower_window
        :if={@may.publish}
        workflow={@workflow}
        form_id={"workflow-lower-form-#{@form_round}"}
        user={@current_user}
      />
      <Parts.ask_window
        :if={@ask}
        workflow={@workflow}
        defaults={@ask}
        evidence={Page.evidence(@workflow)}
        form_id={"workflow-ask-form-#{@form_round}"}
        user={@current_user}
      />
      <RaiseWindow.window
        :if={@raising}
        workflow={@workflow}
        raising={@raising}
        form_id={"workflow-raise-form-#{@form_round}"}
        user={@current_user}
      />
      <RuleWindow.window
        :if={@ruling}
        workflow={@workflow}
        ruling={@ruling}
        form_id={"workflow-rule-form-#{@form_round}"}
        user={@current_user}
      />
      <Parts.step_drawer workflow={@workflow} step={@step} numbers={@step_numbers} />
      <Parts.version_drawer workflow={@workflow} open={@version} />
      <Decide.windows
        request={@trust_request}
        form={@trust_form}
        round={@trust_round}
        user={@current_user}
      />
      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={MishkaAutomationWeb.UIAdapter} />
    </div>
    """
  end

  # "Ask to go up": the window when the rule holds, else what is missing, in a warning toast.
  defp open_ask(socket, workflow, %{ask?: true}) do
    socket
    |> update(:form_round, &(&1 + 1))
    |> assign(:ask, Parts.ask_defaults(workflow, socket.assigns.current_user))
    |> Windows.open(Parts.ask_window_id())
  end

  defp open_ask(socket, _workflow, evidence),
    do: Toast.push(socket, :warn, Page.why_not(evidence), ms: 8000)

  # "Raise anyway": the window for who may, else why not. The page may have changed since it was drawn.
  defp open_raise(socket, workflow, :open) do
    socket
    |> update(:form_round, &(&1 + 1))
    |> assign(:raising, RaiseWindow.opened(workflow, socket.assigns.current_user))
    |> Windows.open(RaiseWindow.id())
  end

  defp open_raise(socket, _workflow, :failing),
    do: Toast.push(socket, :warn, Trust.failing_text())

  defp open_raise(socket, _workflow, _not_offered), do: socket

  defp label(part), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)

  defp description(%{draft: %{"meta" => %{"description" => text}}})
       when is_binary(text) and text != "",
       do: text

  defp description(_workflow), do: nil
end
