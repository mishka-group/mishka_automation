# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Library.StepType do
  @moduledoc """
  One step type's page (#63) at `/admin/dashboard/automation/library/steps/:key`, its tab in the
  address (`?tab=overview|form|used|hooks`; an unknown one opens the first). It opens from a
  step's type name (the builder's Step tab, One workflow's step drawer, One run's step record,
  each through `MishkaAutomationWeb.Routes.step_type_path/1` or
  `MishkaAutomationWeb.StepType.Parts.type_link/1`) until a Library page exists, and keeps
  Workflows marked.

  The page is thin: the step type is `MishkaAutomation.StepType.Page.Record.of/2` (the registry and
  one query for the site's switch) with the count of the workflows that hold it; the other
  numbers read in their own block (`MishkaAutomation.StepType.Page.Numbers`, one query), and each tab
  reads its own. A key no plugin registers is a missing step type, drawn with its rose banner and
  no buttons, never an error; only a key that cannot be a step type's is "not here".

  ## Live

  The numbers follow the site's runs (`MishkaAutomation.Topics.runs/1`): a run that starts or
  moves to its next step is heard, and the numbers are read again once for a burst of changes
  (`MishkaCmsCoreWeb.Live.Admin.LivePage.heard_row/4`), so "Runs today" counts up while the page
  is open.

  It follows the step types the site turned off or on (`MishkaAutomation.Topics.step_type_switches/1`):
  this one switched in another tab reads the step type again (its banner and its buttons). It
  follows the site's workflows (`Topics.workflows/1`): a workflow that holds the step type, or
  held it before its change, reads the Used by count and the Used by table again. A plugin
  started or stopped on a step event (mishka_installer's `:purge_create` of the event) draws the
  Hooks tab again. Each is read once for a burst (`LivePage.soon/2`).

  The page hands its gervaz tables their broadcasts (`MishkaAutomationWeb.Live.tables/4`), so
  Recent runs takes a new step of this type at the top and moves a running one to how it ended,
  and the Live button holds both the numbers and the tables. It hears the step runs too
  (`halt: false`), so the numbers, which count step runs, move with each step and not only with
  its run.

  A master on All sites sees the numbers, the workflows and the runs of every site, each row with its site
  (`MishkaAutomation.Hub.Numbers.scope/2`); one site picked in the top bar, they are that site's.

  ## Try its form

  The window draws the step type's form (`MishkaAutomation.StepType.Page.TryForm`) with two
  buttons that both submit it. "Check the form" only checks it. "Run it once in the sandbox"
  checks it and, once it passes, runs that one step in the sandbox on the site
  (`MishkaAutomation.StepType.Page.TryRun.start/3`); a refused form says why under its fields and
  never runs. The window then shows the run's state, what the step found, its error, and "Open the
  run and its log" (the run's page on that step). The page follows the try's run
  (`MishkaAutomation.Topics.run/1`) and reads it again once for each burst of its broadcasts
  (`LivePage.soon/2`), so the panel moves from running to its end with no polling. What was typed
  stays in the form after a press. A master on All sites picks the site it runs on in the form.
  A refusal (no project, no permission) is said in the window as a sentence.

  ## Parts

  Everything another extension may add comes through `MishkaCmsCoreWeb.Live.Admin.PageParts`
  for the page `automation.step_type`, ours registered the same way
  (`MishkaAutomation.Hooks.StepTypePage`):

    * `:tab`: the tabs, each a LiveComponent given the record;
    * `:header_action`: the buttons of the head, pressed through their `handle`
      (`MishkaAutomationWeb.StepType.Actions` for ours);
    * `:fact`: rows of the Overview's "What it is".

  Every part is given the context `%{actor:, site_id:, record:}`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.library.step")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Hooks.StepTypePage
  alias MishkaAutomation.Hub.Numbers, as: HubNumbers
  alias MishkaAutomation.StepType.Page.{Numbers, Record, TryForm, TryRun}
  alias MishkaAutomation.{StepTypeSwitch, Topics, Workflow}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.StepType.{Actions, Parts}
  alias MishkaAutomationWeb.StepType.Tabs.Hooks
  alias MishkaAutomationWeb.Template.Parts, as: TemplateParts
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, Panel, RecordPage, Windows}
  alias MishkaGervaz.Toast
  alias MishkaGervaz.UIAdapters.Tailwind

  @page MishkaAutomation.Events.step_type_page()
  @hook_drawer "step-type-hook-drawer"
  @longest_key 120
  @key ~r/^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)?$/

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(
        page_title: gettext("Step type"),
        record: nil,
        tabs: [],
        tab: nil,
        header_parts: [],
        context: %{},
        params: %{},
        form_round: 0,
        may_switch: false,
        hook: nil,
        try_site: nil,
        try_values: %{},
        try_workflow: nil,
        try_result: nil,
        try_error: nil,
        try_topics: []
      )
      |> Windows.attach(start_over: :form_round)
      |> Leave.attach(params: ["tab"])
      |> Toast.attach()
      |> MishkaAutomationWeb.Live.tables(&topics/1, &read_numbers/1, halt: false)

    # A plugin started or stopped on a step event changes the Hooks tab (the installer rebuilt
    # the event).
    if connected?(socket), do: MishkaInstaller.subscribe("event")

    {:ok, new_socket}
  end

  defp topics(site_id),
    do: Topics.runs(site_id) ++ Topics.step_type_switches(site_id) ++ Topics.workflows(site_id)

  @step_events [
    MishkaAutomation.Events.step_before_run(),
    MishkaAutomation.Events.step_after_run(),
    MishkaAutomation.Events.step_on_error()
  ]

  @impl true
  def handle_params(%{"key" => key} = params, _uri, socket) do
    new_socket =
      socket
      |> assign(:params, Map.take(params, ["tab"]))
      |> load(key)

    {:noreply, new_socket}
  end

  defp load(socket, key) do
    case String.length(key) <= @longest_key and Regex.match?(@key, key) do
      true -> put_record(socket, read(key, socket.assigns.current_user))
      false -> assign(socket, record: nil, tabs: [], tab: nil)
    end
  end

  defp read(key, user) do
    {:ok, used_by} = Numbers.used_by(key, scope(user))
    key |> Record.of(user.site_id, user) |> Map.put(:used_by, used_by)
  end

  # The site's, or every site's for a master on All sites.
  defp scope(user), do: HubNumbers.scope(user, user.site_id)

  defp put_record(socket, record) do
    user = socket.assigns.current_user
    base = %{actor: user, site_id: record.site_id, record: record}
    context = Map.put(base, :facts, PageParts.all(@page, :fact, base))
    tabs = PageParts.all(@page, :tab, context)
    same? = match?(%Record{key: key} when key == record.key, socket.assigns.record)

    socket
    |> assign(
      page_title: record.label,
      record: record,
      context: context,
      tabs: tabs,
      tab: RecordPage.tab(tabs, socket.assigns.params),
      header_parts: PageParts.all(@page, :header_action, context),
      may_switch: StepTypePage.switcher?(user)
    )
    |> numbers(same?)
  end

  # The numbers are read once for a step type; a tab change or a switch keeps them.
  defp numbers(socket, true), do: socket

  defp numbers(socket, false), do: read_numbers(socket)

  defp read_numbers(%{assigns: %{record: %Record{key: key}, current_user: user}} = socket),
    do: Panel.read(socket, :numbers, fn -> Numbers.read(key, scope(user)) end)

  defp read_numbers(socket), do: socket

  defp reload(%{assigns: %{record: %Record{key: key}}} = socket),
    do: put_record(socket, read(key, socket.assigns.current_user))

  defp reload(socket), do: socket

  ## What the person presses

  @impl true
  def handle_event("part", %{"kind" => "header_action", "key" => key} = params, socket) do
    new_socket =
      socket.assigns.header_parts
      |> PageParts.handle(key, socket, params)
      |> reload()

    {:noreply, new_socket}
  end

  def handle_event("do_turn_off", %{"reason" => reason}, socket) do
    case Actions.turn_off(socket, reason) do
      {:ok, new_socket} -> {:noreply, reload(new_socket)}
      {:error, new_socket} -> {:noreply, new_socket}
    end
  end

  def handle_event("open_hook", %{"place" => place, "index" => index}, socket) do
    new_socket =
      socket
      |> assign(:hook, hook(socket.assigns.record, place, index))
      |> Windows.open(@hook_drawer, :drawer)

    {:noreply, new_socket}
  end

  def handle_event("panel_retry", %{"key" => key}, %{assigns: %{tab: %{component: tab}}} = socket)
      when tab != nil do
    send_update(tab, id: "step-type-tab-" <> socket.assigns.tab.key, retry: key)
    {:noreply, socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp hook(%Record{} = record, place, index) do
    case Integer.parse(to_string(index)) do
      {n, ""} when n >= 0 -> record |> Hooks.places() |> Hooks.hook(place, n)
      _bad -> nil
    end
  end

  defp hook(_record, _place, _index), do: nil

  @impl true
  def handle_info(
        %Phoenix.Socket.Broadcast{
          payload: %Ash.Notifier.Notification{resource: StepTypeSwitch, data: %{key: key}}
        },
        %{assigns: %{record: %Record{key: key}}} = socket
      ),
      do: {:noreply, LivePage.soon(socket, &reload/1)}

  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %Ash.Notifier.Notification{resource: StepTypeSwitch}},
        socket
      ),
      do: {:noreply, socket}

  def handle_info(
        %Phoenix.Socket.Broadcast{
          payload: %Ash.Notifier.Notification{resource: Workflow} = notification
        },
        %{assigns: %{record: %Record{key: key}}} = socket
      ) do
    case holds?(notification, key) do
      true -> {:noreply, LivePage.soon(socket, &used_again/1)}
      false -> {:noreply, socket}
    end
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %Ash.Notifier.Notification{resource: Workflow}},
        socket
      ),
      do: {:noreply, socket}

  def handle_info(%Phoenix.Socket.Broadcast{topic: topic} = message, socket) do
    case topic in socket.assigns.try_topics do
      true -> {:noreply, LivePage.soon(socket, &read_try/1)}
      false -> {:noreply, LivePage.heard_row(socket, message, %{}, &read_numbers/1)}
    end
  end

  def handle_info({:form_saved, :create, %TryForm{run: true} = form}, socket),
    do: {:noreply, socket |> kept(form) |> run_try(form)}

  def handle_info({:form_saved, :create, %TryForm{} = form}, socket) do
    new_socket =
      socket
      |> kept(form)
      |> Toast.push(
        :info,
        gettext("The form is complete. In the builder this would be saved on the step.")
      )

    {:noreply, new_socket}
  end

  def handle_info({:site_picked, TryForm, site_id}, socket),
    do: {:noreply, assign(socket, :try_site, site_id)}

  def handle_info({:form_cancelled, TryForm}, socket),
    do: {:noreply, Windows.close(socket, Actions.try_window_id())}

  def handle_info({:toast_undo, {:turn_on, [_key]}}, socket),
    do: {:noreply, socket |> Actions.turn_on(%{}) |> reload()}

  def handle_info(%{channel: "event", status: :purge_create, data: event}, socket)
      when event in @step_events,
      do: {:noreply, LivePage.soon(socket, &hooks_again/1)}

  def handle_info(_message, socket), do: {:noreply, socket}

  # A workflow holds the step type, or held it before the change: its Used by moves.
  defp holds?(%{data: workflow, changeset: changeset}, key) do
    before = with %{data: %Workflow{} = was} <- changeset, do: was

    Enum.any?([workflow, before], fn
      %Workflow{step_types: [_ | _] = keys} -> key in keys
      _none -> false
    end)
  end

  # The Used by count of the head and the open Used by tab's rows, read again.
  defp used_again(%{assigns: %{record: %Record{key: key}}} = socket) do
    send_update(MishkaGervaz.Table.Web.Live, id: "step-type-used-" <> key, gervaz_refresh: true)
    reload(socket)
  end

  defp used_again(socket), do: socket

  # The Hooks tab's places and table, drawn again from the installer's registry.
  defp hooks_again(%{assigns: %{record: %Record{key: key}}} = socket) do
    send_update(MishkaGervaz.Table.Web.Live, id: "step-type-hooks-" <> key, gervaz_refresh: true)
    reload(socket)
  end

  defp hooks_again(socket), do: socket

  ## Run it once in the sandbox

  # What was typed is the form's start after it saves, so a second press tries it again.
  defp kept(socket, form) do
    values = %{
      name: form.name,
      output: form.output,
      on_fail: to_string(form.on_fail),
      settings: form.settings || %{}
    }

    assign(socket, :try_values, values)
  end

  # It runs on the page's own site; on All sites on the one a master picked in the form.
  defp run_try(%{assigns: %{record: %Record{site_id: nil}}} = socket, %{site_id: nil}),
    do: assign(socket, :try_error, gettext("Pick the site it runs on first."))

  defp run_try(%{assigns: %{record: record}} = socket, form) do
    on_site = assign(socket, :try_site, record.site_id || form.site_id)
    started = TryRun.start(form, on_site.assigns.try_workflow, try_opts(on_site))

    on_site
    |> follow_try(nil)
    |> tried(started)
  end

  defp tried(socket, {:ok, workflow, run}) do
    socket
    |> assign(try_workflow: workflow, try_error: nil)
    |> follow_try(run.id)
    |> assign(:try_result, TryRun.result(run.id, try_opts(socket)))
  end

  defp tried(socket, {:error, workflow, error}) do
    resource = if workflow, do: MishkaAutomation.Run, else: MishkaAutomation.Workflow

    assign(socket,
      try_workflow: workflow,
      try_result: nil,
      try_error: MishkaGervaz.Errors.extract_error_message(error, resource)
    )
  end

  # The page hears only the try it shows: the one before is let go.
  defp follow_try(socket, run_id) do
    Enum.each(socket.assigns.try_topics, &Phoenix.PubSub.unsubscribe(MishkaCmsCore.PubSub, &1))
    topics = if run_id, do: Topics.run(run_id), else: []
    Enum.each(topics, &Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, &1))
    assign(socket, :try_topics, topics)
  end

  defp read_try(%{assigns: %{try_result: %{run_id: run_id}}} = socket),
    do: assign(socket, :try_result, TryRun.result(run_id, try_opts(socket)))

  defp read_try(socket), do: socket

  defp try_opts(socket),
    do: [
      actor: socket.assigns.current_user,
      tenant: socket.assigns.record.site_id || socket.assigns.try_site
    ]

  ## Drawing

  @impl true
  def render(%{record: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="step-type-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <RecordPage.not_here
        title={gettext("This step type is not here")}
        text={gettext("A step type's key is small letters, digits and _, like http or seo.titles.")}
        back={gettext("Back to the Library")}
        navigate={Routes.library_path()}
      />
    </div>
    """
  end

  def render(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="step-type-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <RecordPage.head
        title={@record.label}
        title_class={[Components.serif_font(), "[overflow-wrap:anywhere]"]}
        trail={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Library"), navigate: Routes.library_path()},
          %{label: gettext("Step type")}
        ]}
      >
        <:pill>
          <Parts.state_pill record={@record} />
          <Components.chip testid="step-type-key">
            <span class={Components.mono_font()}>{@record.key}</span>
          </Components.chip>
          <Components.chip :if={@record.shelf} testid="step-type-shelf">
            {@record.shelf}
          </Components.chip>
        </:pill>
        <:sub><span class="[overflow-wrap:anywhere]">{@record.summary}</span></:sub>
        <:actions>
          <MishkaAutomationWeb.Live.switch held={@live_held} />
          <Components.action_button
            :for={part <- @header_parts}
            icon={part.icon}
            variant={variant(part)}
            phx-click="part"
            phx-value-kind="header_action"
            phx-value-key={part.key}
            data-testid={"step-type-header-#{part.key}"}
          >
            {label(part)}
          </Components.action_button>
        </:actions>
      </RecordPage.head>
      <LivePage.live_band held={@live_held} testid="page-live-band" />

      <Parts.banner record={@record} may_switch={@may_switch} />
      <p
        :if={is_nil(@record.site_id)}
        class="m-0 text-xs font-semibold text-[#6f6d68]"
        data-testid="step-type-all-sites"
      >
        {gettext("Pick a site in the top bar to turn this step type off there.")}
      </p>

      <Panel.panel
        :let={numbers}
        async={@numbers}
        key={:numbers}
        rows={1}
      >
        <Parts.numbers record={@record} numbers={numbers} />
      </Panel.panel>

      <RecordPage.tabs
        tabs={RecordPage.tab_links(@tabs, @record, Routes.step_type_path(@record.key), @params)}
        tab={@tab && @tab.key}
      />
      <PageParts.part
        :if={@tab}
        part={@tab}
        id={"step-type-tab-" <> @tab.key}
        record={@record}
        context={@context}
      />

      <.try_window
        :if={!@record.missing?}
        record={@record}
        round={@form_round}
        user={@current_user}
        site_id={@record.site_id || @try_site}
        values={@try_values}
        result={@try_result}
        error={@try_error}
      />
      <.hook_drawer hook={@hook} />
      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  attr(:record, Record, required: true)
  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)

  attr(:site_id, :string,
    default: nil,
    doc: "where it runs: the page's site, or the one picked in the form"
  )

  attr(:values, :map, default: %{})
  attr(:result, :map, default: nil)
  attr(:error, :string, default: nil)

  defp try_window(assigns) do
    assigns =
      assign(assigns, id: Actions.try_window_id(), form_id: "step-type-try-form-#{assigns.round}")

    ~H"""
    <UIAdapter.window
      id={@id}
      icon="edit"
      class="sm:w-[min(720px,calc(100vw-48px))]"
      title={gettext("{$title}: its settings", title: @record.label)}
      sub={
        gettext(
          "This is the form the builder shows for a step of this type. It is built from the schema of the step."
        )
      }
      request_close={Windows.ask_close(@id)}
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={TryForm}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={
          Map.merge(
            %{
              key: @record.key,
              site_id: @site_id,
              actor: @user,
              name: @record.label,
              output: @record.key |> String.split(".") |> List.last(),
              on_fail: "retry"
            },
            @values
          )
        }
      />
      <.try_result result={@result} error={@error} />
      <:footer>
        <p
          class="m-0 flex-[1_1_200px] text-[11.5px] leading-[1.45] font-semibold text-[#6f6d68]"
          data-testid="step-type-try-note"
        >
          {gettext(
            "A run in the sandbox reaches no other server: every outside action, a web request that only reads too, is only written down, not done. Nothing is saved, and no workflow changes."
          )}
        </p>
        <span class="flex-auto"></span>
        <button
          type="button"
          phx-click={Windows.ask_close(@id)}
          data-testid="step-type-try-cancel"
          class="h-10 rounded-[11px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-bold text-[#3a382f] hover:bg-[#faf9f6]"
        >
          {gettext("Close")}
        </button>
        <button
          type="submit"
          form={@form_id <> "-form"}
          name="form[run]"
          value="false"
          data-testid="step-type-try-check"
          class={[
            "inline-flex h-10 items-center gap-2 rounded-[11px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-bold text-[#3a382f] hover:bg-[#faf9f6]",
            Tailwind.working_class()
          ]}
        >
          <Tailwind.working label={gettext("Checking…")}>
            {gettext("Check the form")}
          </Tailwind.working>
        </button>
        <button
          type="submit"
          form={@form_id <> "-form"}
          name="form[run]"
          value="true"
          data-testid="step-type-try-run"
          class={[
            "inline-flex h-10 items-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[18px] text-[13px] font-bold text-white shadow-[0_5px_14px_rgba(79,75,204,0.28)] hover:opacity-95 disabled:cursor-not-allowed disabled:opacity-50",
            Tailwind.working_class()
          ]}
        >
          <Tailwind.working label={gettext("Starting…")}>
            {gettext("Run it once in the sandbox")}
          </Tailwind.working>
        </button>
      </:footer>
    </UIAdapter.window>
    """
  end

  attr(:result, :map, default: nil)
  attr(:error, :string, default: nil)

  defp try_result(assigns) do
    ~H"""
    <p
      :if={@error}
      class="mt-3 mb-0 rounded-xl border border-[#f0c9d2] bg-[#fbeef1] px-3 py-2.5 text-[12.5px] font-semibold text-[#a23a52]"
      role="alert"
      data-testid="step-type-try-refused"
    >
      {@error}
    </p>
    <section
      :if={@result}
      class="mk-in mt-3 flex flex-col gap-2 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3.5 py-3"
      data-testid="step-type-try-result"
      data-state={@result.state}
    >
      <div class="flex flex-wrap items-center gap-2">
        <Components.run_pill
          state={run_state(@result.state)}
          sandbox={true}
          testid="step-type-try-state"
        />
        <span class="flex-auto text-[12.5px] font-bold text-[#3a382f]">
          {result_text(@result.state)}
        </span>
      </div>
      <p class="m-0 text-[12px] font-semibold text-[#3a382f]" data-testid="step-type-try-step">
        {TemplateParts.word(@result.status)}
        <span :if={@result.outcome}>
          · <span class={Components.mono_font()}>{@result.outcome}</span>
        </span>
      </p>
      <p
        :if={@result.detail && @result.status != :failed}
        class="m-0 text-[12px] font-medium text-[#5c5a54]"
        data-testid="step-type-try-detail"
      >
        {@result.detail}
      </p>
      <p
        :if={@result.status == :failed}
        class="m-0 text-[12px] font-semibold text-[#a23a52]"
        data-testid="step-type-try-error"
      >
        {@result.error}
      </p>
      <.link
        href={@result.path}
        target="_blank"
        rel="noopener"
        class="text-[12px] font-extrabold text-[#4f4bcc] no-underline"
        data-testid="step-type-try-open-run"
      >
        {gettext("Open the run and its log in a new tab")}
      </.link>
    </section>
    """
  end

  defp run_state(:running), do: :run
  defp run_state(done) when done in [:ok, :warned], do: done
  defp run_state(_failed), do: :fail

  defp result_text(:running), do: gettext("Running once in the sandbox…")
  defp result_text(done) when done in [:ok, :warned], do: gettext("The sandbox run is done.")
  defp result_text(_failed), do: gettext("The sandbox run failed.")

  attr(:hook, :map, default: nil)

  defp hook_drawer(assigns) do
    assigns = assign(assigns, :id, @hook_drawer)

    ~H"""
    <Windows.drawer
      id={@id}
      title={(@hook && @hook.title) || gettext("A hook")}
      sub={@hook && @hook.where}
      icon="hero-puzzle-piece"
    >
      <div :if={@hook} class="flex flex-col gap-4" data-testid="step-type-hook-drawer">
        <div class="flex flex-wrap gap-1.5">
          <Components.chip testid="step-type-hook-can">{@hook.can}</Components.chip>
        </div>
        <section>
          <h3 class="m-0 text-[12px] font-bold text-[#6f6d68]">{gettext("What it does")}</h3>
          <p class="mt-1 mb-0 text-[13px] font-medium text-[#3a382f]">{@hook.does}</p>
        </section>
        <section>
          <h3 class="m-0 text-[12px] font-bold text-[#6f6d68]">{gettext("The hook")}</h3>
          <dl class="m-0 mt-1.5 flex flex-col">
            <div class="flex justify-between gap-3 border-b border-[#f0efea] py-2">
              <dt class="text-[12px] font-semibold text-[#6f6d68]">{gettext("Runs")}</dt>
              <dd class="m-0 text-[12.5px] font-semibold">{@hook.place}</dd>
            </div>
            <div class="flex justify-between gap-3 border-b border-[#f0efea] py-2">
              <dt class="text-[12px] font-semibold text-[#6f6d68]">
                {gettext("Order in this place")}
              </dt>
              <dd class="m-0 text-[12.5px] font-semibold">{@hook.order}</dd>
            </div>
            <div class="flex justify-between gap-3 py-2">
              <dt class="text-[12px] font-semibold text-[#6f6d68]">{gettext("Comes from")}</dt>
              <dd class={["m-0 text-right text-[12px] font-semibold", Components.mono_font()]}>
                {@hook.from}
              </dd>
            </div>
          </dl>
        </section>
        <p
          :if={@hook.note}
          class="m-0 text-[12.5px] font-medium text-[#3a382f]"
          data-testid="step-type-hook-note"
        >
          {@hook.note}
        </p>
        <p class="m-0 rounded-xl bg-[#f2f1ec] px-3 py-2.5 text-xs font-medium text-[#5c5a54]">
          {gettext(
            "A hook is a plugin on an event of the engine. Another plugin can add its own hook in this place without a change to the engine."
          )}
        </p>
      </div>
      <:actions>
        <Components.action_button
          :if={@hook && @hook[:plugin]}
          icon="plug"
          navigate={Routes.plugin_path(@hook.plugin)}
          data-testid="step-type-hook-plugin"
        >
          {gettext("Open its plugin")}
        </Components.action_button>
        <Components.action_button
          phx-click={Windows.ask_close(@id)}
          data-testid="step-type-hook-close"
        >
          {gettext("Close")}
        </Components.action_button>
      </:actions>
    </Windows.drawer>
    """
  end

  defp variant(%{key: "new_workflow"}), do: :primary
  defp variant(%{tone: :danger}), do: :danger
  defp variant(_part), do: :secondary

  defp label(part), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)
end
