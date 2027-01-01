# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.RunLog do
  @moduledoc """
  The run log (#33): the latest run of the workflow in one line, `run {id} · {what it is doing}`,
  with "Open the run"; before the first run, "Try it in the sandbox", which starts the builder's
  Preview on the canvas (its `preview_toggle`), as the top bar's Preview does. The line carries
  its whole text as a title, so a narrow window that cuts it still tells it on hover.

  `bar/1` is the design's dark line at the foot of the canvas, in three states (no run, running,
  ended), read from the builder's overlay (`MishkaAutomationWeb.Builder.Live`), so it follows the
  run as it moves. `foot/1` draws it there: the workflow kind's `chrome footer`
  (`MishkaAutomationWeb.Builder.WorkflowKind`). Once the workflow has a run, the line has a
  chevron that opens it into the run panel (`MishkaAutomationWeb.Builder.RunLog.Panel`).
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Builder.{Live, Nodes}
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Run.Words
  alias Phoenix.LiveView.JS

  attr(:session, :map, required: true, doc: "the builder's session of the workflow")
  attr(:overlay, :map, default: %{}, doc: "the builder's overlay of the latest run")
  attr(:kind, :atom, default: nil)
  attr(:current_user, :any, default: nil)
  attr(:editable?, :boolean, default: false, doc: "whether this page may change the draft now")

  @doc "The run log along the foot of the builder's canvas: the line, or the run panel."
  def foot(assigns) do
    ~H"""
    <span
      :if={@overlay[:wish?]}
      id="automation-opens-assistant"
      data-testid="builder-opens-assistant"
      hidden
      phx-mounted={JS.push("set_rail_tab", value: %{tab: "assistant"})}
    />
    <.newer_draft :if={@overlay[:newer_draft]} session={@session} />
    <div :if={is_nil(@overlay[:run])} class="bg-(--pb-work) px-3.5 pb-3 pt-2">
      <.bar overlay={@overlay} />
    </div>
    <.live_component
      :if={@overlay[:run]}
      module={__MODULE__.Panel}
      id="automation-run-panel"
      session={@session}
      overlay={@overlay}
      current_user={@current_user}
      editable?={@editable?}
    />
    """
  end

  attr(:session, :map, required: true)

  @doc """
  The line over the run log when a draft of this workflow was saved outside this builder's
  session (an agent's `workflows.draft` around it, another page): Reload opens the builder again,
  which brings the newer draft in, as one undo step beside unsaved changes.
  """
  def newer_draft(assigns) do
    ~H"""
    <div
      data-testid="builder-newer-draft"
      role="status"
      class="flex items-center gap-2 bg-(--pb-warning-soft) px-3.5 py-2 text-[12px] font-medium text-(--pb-warning)"
    >
      <span class="min-w-0 flex-1">{gettext(
        "A newer draft of this workflow was saved outside this builder."
      )}</span>
      <a
        href={Routes.builder_path(@session.resource_id)}
        data-testid="builder-newer-draft-reload"
        class="font-semibold underline"
      >
        {gettext("Reload")}
      </a>
    </div>
    """
  end

  @doc "Which of the bar's three states the overlay is in: `:none`, `:running` or `:ended`."
  @spec state(map()) :: :none | :running | :ended
  def state(%{run: %{state: state}}) when state in [:held, :queued, :running, :waiting],
    do: :running

  def state(%{run: %{state: _ended}}), do: :ended
  def state(_overlay), do: :none

  attr(:id, :string, default: "automation-run-log-bar")
  attr(:overlay, :map, default: %{}, doc: "the builder's overlay of the latest run")

  attr(:open, :any,
    default: nil,
    doc: "what the chevron sends to open the run panel; none without"
  )

  attr(:target, :any, default: nil, doc: "the component `open` is sent to")

  @doc "The run log line: no run yet, a run going, or how the latest one ended, with its link."
  def bar(assigns) do
    run = assigns.overlay[:run]

    assigns =
      assign(assigns, state: state(assigns.overlay), run: run, dot: dot(run), text: text(run))

    ~H"""
    <div
      id={@id}
      data-testid="run-log-bar"
      data-state={@state}
      class="flex items-center gap-3 rounded-[12px] bg-(--pb-code) px-4 py-2.5 font-['JetBrains_Mono',monospace] text-[12px] text-(--pb-code-text-bright)"
    >
      <span
        class={["size-2 flex-none rounded-full", @dot.class]}
        data-testid="run-log-dot"
        data-state={@dot.state}
      />
      <span class="min-w-0 flex-1 truncate" title={@text} data-testid="run-log-line">
        {@text}
      </span>
      <a
        :if={@run}
        data-testid="run-log-open"
        href={Routes.run_path(@run.id)}
        class="flex-none font-sans text-[12px] font-bold text-(--pb-code-violet)"
      >
        {gettext("Open the run")}
      </a>
      <button
        :if={is_nil(@run)}
        type="button"
        data-testid="run-log-try"
        phx-click="preview_toggle"
        class="flex-none font-sans text-[12px] font-bold text-(--pb-code-violet)"
      >
        {gettext("Try it in the sandbox")}
      </button>
      <button
        :if={@run && @open}
        type="button"
        id={"#{@id}-expand"}
        data-testid="run-log-expand"
        phx-click={@open}
        phx-target={@target}
        title={gettext("Open the run panel")}
        aria-label={gettext("Open the run panel")}
        aria-expanded="false"
        class="grid size-6 flex-none place-items-center rounded-[7px] text-(--pb-code-violet) hover:bg-(--pb-code-hover-2) focus-visible:outline-2 focus-visible:outline-(--pb-code-focus)"
      >
        <MishkaCmsBuilderWeb.Live.Panels.icon name={:chevron_up} size={15} />
      </button>
    </div>
    """
  end

  @doc """
  The dot of the drawn run, in the colours of its steps' dots (`Nodes.dot_of/1`): green when it
  finished well, amber with a warning or while it waits, red when it failed, grey when it was stopped,
  skipped or none ran yet.
  """
  @spec dot(map() | nil) :: %{state: atom(), class: String.t()}
  def dot(nil), do: Nodes.dot_of(:not_reached)

  # A waiting step's amber pulses; a run that ended does not.
  def dot(%{state: :succeeded, warned: true}),
    do: %{state: :waiting, class: "bg-(--pb-warning-solid-3)"}

  def dot(%{state: :succeeded}), do: Nodes.dot_of(:done)
  def dot(%{state: :failed}), do: Nodes.dot_of(:failed)
  def dot(%{state: :waiting}), do: Nodes.dot_of(:waiting)
  def dot(%{state: state}) when state in [:cancelled, :skipped], do: Nodes.dot_of(:not_reached)
  def dot(_running), do: Nodes.dot_of(:running)

  @doc ~s(The run log's words: "run #48,214 · It finished well", or the line before any run.)
  @spec text(map() | nil) :: String.t()
  def text(nil), do: gettext("no run yet · try it in the sandbox to see one here")

  def text(run) do
    case state(%{run: run}) do
      :ended -> gettext("run {$number}", number: Words.number(run)) <> " · " <> Live.line(run)
      _going -> Live.line(run)
    end
  end
end

defmodule MishkaAutomationWeb.Builder.RunLog.Panel do
  @moduledoc """
  The run panel (#33): the run log line opened into a drawer at the foot of the canvas, the
  builder's kind drawer (`MishkaCmsBuilderWeb.Live.KindDrawer`), as the page editor's Code
  Editor opens from its strip. It opens closed, as the line with a chevron, on every page load:
  the builder keeps no place for one reader's choice on one workflow. Closed by its chevron, the
  drawer folds down to the line's height and the line then fades in where it was, so the canvas
  above grows once and never jumps; on a page load the line is simply there.

  Open, its head says the run's facts: a sandbox or a real run and its number, its state with how
  long it took, the version it is pinned to or "draft, not a version", and who started it and
  when, with "Open the run" and the chevron that closes it. Its left column lists the steps of the
  canvas in the canvas's order, nested as its groups nest, each with its dot in the overlay's
  colours (`MishkaAutomationWeb.Builder.Nodes.dot_of/1`) and its time. The step the canvas has
  chosen is the panel's too; pressing one chooses it on the canvas
  (`MishkaCmsBuilder.DocumentSession.select/3`). With none chosen it shows the step the run is at.

  For the chosen step, four tabs:

    * **Settings**, its settings as JSON in the builder's code box
      (`MishkaCmsBuilderWeb.Live.KindCode.box/1`). A page that may change the draft applies them
      (`settings_apply`): `MishkaAutomationWeb.Builder.Code.from_settings_code/2` checks them with
      the step type's settings and answers the Setup form's op, made through the editor's session
      (`MishkaCmsBuilder.DocumentSession.apply_ops/4`, the kind's checks and the undo history);
      what stops it is drawn in the box with its line. A page that watches reads them only;
    * **Input**, **Output** and **Log**, what the step's newest step run received and handed on,
      and the lines of all its step runs, those before a wait too (`MishkaAutomation.RunEvent`'s
      `:of_step_runs`), read only.

  A sandbox run ends with a line that says what the sandbox held back
  (`MishkaAutomation.Engine.Sandbox`): steps that change something were written down and not
  done, and a step that asks a person was answered by the sandbox; a step set to run for real
  called its model; the rest ran as in a real run.

  ## Reads

  The panel follows the builder's overlay, which is read again as the run moves, so its dots,
  times and state move without a read of its own. It reads only while open: the run's facts once
  per run (one read, with who started it and the version's number), and the chosen step's step
  run with its log once per step run and state (two reads), each async, a same-size skeleton
  meanwhile.

  ## Telemetry

    * `[:mishka_cms, :automation_builder, :settings_code]` when settings were applied or refused,
      with the measurement `:ops` and the metadata `:workflow_id` and `:outcome` (`:made`,
      `:unchanged` or `:refused`).
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Engine.Errors
  alias MishkaAutomation.{Run, RunEvent, StepRun}
  alias MishkaAutomation.SiteClock
  alias MishkaAutomationWeb.Builder.{Code, Live, Nodes, RunLog, Snapshot}
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Run.Parts, as: RunParts
  alias MishkaCmsBuilder.{DocumentSession, Graph}
  alias MishkaCmsBuilderWeb.Live.{KindCode, KindDrawer}
  alias MishkaCmsCore.Localized
  alias MishkaGervaz.Messages
  alias Phoenix.LiveView.AsyncResult
  alias Phoenix.LiveView.JS

  @tabs ~w(settings input output log)

  @line_height 64
  @arrive {"transition-opacity ease-out duration-150", "opacity-0", "opacity-100"}

  @impl true
  def mount(socket) do
    new_socket =
      assign(socket,
        open?: false,
        closed_now?: false,
        picked: nil,
        tab: "settings",
        facts: AsyncResult.loading(),
        facts_of: nil,
        details: nil,
        details_of: nil,
        findings: [],
        said: nil,
        round: 0
      )

    {:ok, new_socket}
  end

  @impl true
  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> chosen()
      |> read()

    {:ok, new_socket}
  end

  # The step the panel shows: the canvas's chosen step, else the one pressed here, else the step
  # the run is at, else the first. A step chosen anew starts with no findings.
  defp chosen(%{assigns: %{session: session, overlay: overlay, picked: picked}} = socket) do
    graph = session.document

    id =
      [selected(session), picked, overlay[:run][:step]]
      |> Enum.find(&match?(%Graph.Node{}, Graph.get(graph, &1)))
      |> then(&(&1 || first_step(graph)))

    case socket.assigns[:chosen] do
      ^id -> socket
      _other -> assign(socket, chosen: id, findings: [], said: nil)
    end
  end

  defp selected(%{selection: {:node, id}}), do: id
  defp selected(_session), do: nil

  defp first_step(%Graph{nodes: [node | _rest]}), do: node.id
  defp first_step(_graph), do: nil

  defp closed_now(%{assigns: %{open?: open?}} = socket),
    do: assign(socket, :closed_now?, not open?)

  defp read(%{assigns: %{open?: false}} = socket), do: socket

  defp read(socket), do: socket |> read_facts() |> read_details()

  defp read_facts(%{assigns: %{facts_of: id, overlay: %{run: %{id: id}}}} = socket), do: socket

  defp read_facts(%{assigns: %{overlay: %{run: %{id: id}}}} = socket) do
    actor = socket.assigns.current_user
    site = site(socket.assigns.session)

    socket
    |> assign(facts_of: id, facts: AsyncResult.loading())
    |> Messages.start_read(:facts, fn -> run_facts(id, actor, site) end)
  end

  defp read_facts(socket), do: socket

  defp read_details(%{assigns: %{chosen: chosen, overlay: overlay}} = socket) do
    case Map.get(overlay[:ran] || %{}, chosen) do
      %{ids: ids, state: state} -> details(socket, {ids, state})
      nil -> assign(socket, details: nil, details_of: nil)
    end
  end

  defp details(%{assigns: %{details_of: same}} = socket, same), do: socket

  defp details(socket, {ids, _state} = of) do
    actor = socket.assigns.current_user
    site = site(socket.assigns.session)
    reset? = not same_step?(socket.assigns.details_of, ids)

    loading =
      case {reset?, socket.assigns.details} do
        {false, %AsyncResult{} = shown} -> AsyncResult.loading(shown)
        _new_step -> AsyncResult.loading()
      end

    socket
    |> assign(details_of: of, details: loading)
    |> Messages.start_read(:details, fn -> step_details(ids, actor, site) end)
  end

  # A step that went on after a wait has one step run more: what it showed stays until its new lines
  # are read.
  defp same_step?({[first | _more], _state}, [first | _all]), do: true
  defp same_step?(_none, _ids), do: false

  defp run_facts(id, actor, site) do
    with {:ok, run} <-
           Ash.get(Run, id,
             actor: actor,
             tenant: site,
             load: [:started_by_text, version: [:number]]
           ) do
      {:ok, %{by: run.started_by_text, version: run.version && run.version.number}}
    end
  end

  # The newest step run says what the step was given and what it answered; its log is of them all.
  defp step_details(ids, actor, site) do
    opts = [actor: actor, tenant: site]

    with {:ok, step_run} <- Ash.get(StepRun, List.last(ids), opts),
         {:ok, lines} <-
           RunEvent
           |> Ash.Query.for_read(:of_step_runs, %{step_run_ids: ids}, opts)
           |> Ash.read() do
      {:ok,
       %{
         input: input(step_run),
         output: output(step_run),
         log: MishkaAutomation.People.named_lines(lines, actor)
       }}
    end
  end

  defp input(step_run), do: RunParts.json(step_run.input)

  defp output(%{state: :failed, error: error}) when is_binary(error),
    do: gettext("Nothing. It failed: {$error}", error: Errors.readable(error))

  defp output(step_run), do: RunParts.json(step_run.output)

  defp site(session), do: (session.meta || %{})[:site_id] || session.site_id

  @impl true
  def handle_async(name, answer, socket) do
    case Messages.read_answered(socket, name) do
      {:stale, new_socket} -> {:noreply, new_socket}
      {:fresh, new_socket} -> {:noreply, update(new_socket, name, &answered(&1, answer))}
    end
  end

  defp answered(shown, {:ok, {:ok, value}}), do: AsyncResult.ok(shown, value)
  defp answered(shown, {:ok, {:error, reason}}), do: AsyncResult.failed(shown, {:error, reason})
  defp answered(shown, {:exit, reason}), do: AsyncResult.failed(shown, {:exit, reason})

  @impl true
  def handle_event("toggle", _params, socket) do
    new_socket =
      socket
      |> update(:open?, &(not &1))
      |> closed_now()
      |> read()

    {:noreply, new_socket}
  end

  def handle_event("choose", %{"id" => id}, %{assigns: %{session: session}} = socket) do
    case Graph.get(session.document, id) do
      %Graph.Node{} ->
        DocumentSession.select(session.token, {:node, id}, :canvas)

        new_socket =
          socket
          |> assign(:picked, id)
          |> chosen()
          |> read()

        {:noreply, new_socket}

      _gone ->
        {:noreply, socket}
    end
  end

  def handle_event("tab", %{"tab" => tab}, socket) when tab in @tabs,
    do: {:noreply, assign(socket, :tab, tab)}

  def handle_event("settings_apply", %{"step" => id, "text" => text}, socket) do
    case {may_edit?(socket.assigns), Graph.get(socket.assigns.session.document, id)} do
      {true, %Graph.Node{} = node} -> {:noreply, applied(socket, node, text)}
      _refused -> {:noreply, socket}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp applied(%{assigns: %{session: session, current_user: user}} = socket, node, text) do
    {outcome, ops} =
      case Code.from_settings_code(node, text) do
        {:ok, []} ->
          {:unchanged, []}

        {:ok, ops} ->
          made =
            DocumentSession.apply_ops(session.token, ops, gettext("Changed the settings in code"),
              actor: user,
              params: %{"id" => session.resource_id}
            )

          {made, ops}

        {:error, findings} ->
          {{:error, findings}, []}
      end

    :telemetry.execute(
      [:mishka_cms, :automation_builder, :settings_code],
      %{ops: length(ops)},
      %{workflow_id: session.resource_id, outcome: outcome_word(outcome)}
    )

    said(socket, outcome)
  end

  defp outcome_word(:unchanged), do: :unchanged
  defp outcome_word({:ok, _session}), do: :made
  defp outcome_word(_refused), do: :refused

  defp said(socket, :unchanged),
    do: assign(socket, findings: [], said: gettext("Nothing changed."))

  defp said(socket, {:ok, _session}) do
    socket
    |> assign(findings: [], said: gettext("The settings are applied."))
    |> update(:round, &(&1 + 1))
  end

  defp said(socket, {:error, findings}) when is_list(findings),
    do: assign(socket, findings: KindCode.findings(findings), said: nil)

  defp said(socket, {:error, reason}) when is_binary(reason),
    do: assign(socket, findings: [%{message: reason, line: nil, target: nil}], said: nil)

  defp said(socket, {:error, _reason}),
    do:
      assign(socket,
        findings: [%{message: gettext("The settings could not be applied."), line: nil}],
        said: nil
      )

  # A page may write the settings while it holds the draft and draws it, not a snapshot of it.
  defp may_edit?(%{editable?: true, session: session}), do: is_nil(Snapshot.looked(session))
  defp may_edit?(_assigns), do: false

  @impl true
  def render(%{open?: false} = assigns) do
    assigns =
      assign(assigns, arrive: JS.transition(@arrive, time: 150), line_height: @line_height)

    ~H"""
    <div id={@id} class="flex flex-col">
      <div
        id={"#{@id}-line"}
        style={"height:#{@line_height}px"}
        class="box-border overflow-hidden bg-(--pb-work) px-3.5 pb-3 pt-2"
        phx-mounted={@closed_now? && @arrive}
      >
        <RunLog.bar overlay={@overlay} open="toggle" target={@myself} />
      </div>
    </div>
    """
  end

  def render(assigns) do
    graph = assigns.session.document
    rows = rows(graph)
    node = Graph.get(graph, assigns.chosen)

    assigns =
      assign(assigns,
        run: assigns.overlay.run,
        rows: rows,
        node: node,
        writable?: may_edit?(assigns),
        line_height: @line_height
      )

    ~H"""
    <div id={@id} data-testid="run-panel" class="flex flex-col">
      <KindDrawer.drawer
        id={"#{@id}-drawer"}
        close="toggle"
        target={@myself}
        close_label={gettext("Close the run panel")}
        label={gettext("The latest run")}
        height={340}
        rest_height={@line_height}
      >
        <:head>
          <.head run={@run} facts={@facts} />
        </:head>
        <div class="flex min-h-0 min-w-0 flex-1 flex-col">
          <div class="flex min-h-0 flex-1">
            <nav
              aria-label={gettext("The run's steps")}
              class="w-[264px] flex-none overflow-y-auto border-r border-(--pb-code-line) py-1.5"
              data-testid="run-panel-steps"
            >
              <.row
                :for={row <- @rows}
                row={row}
                overlay={@overlay}
                chosen={@chosen}
                myself={@myself}
              />
            </nav>
            <div class="flex min-h-0 min-w-0 flex-1 flex-col">
              <.step_head node={@node} tab={@tab} myself={@myself} />
              <.tab_body
                :if={@node}
                id={@id}
                tab={@tab}
                node={@node}
                details={@details}
                ran={Map.get(@overlay[:ran] || %{}, @chosen)}
                writable?={@writable?}
                findings={@findings}
                said={@said}
                round={@round}
                myself={@myself}
              />
              <p
                :if={is_nil(@node)}
                class="px-4 py-6 text-center text-[12px] font-medium text-(--pb-code-text-muted)"
              >
                {gettext("Choose a step.")}
              </p>
            </div>
          </div>
          <p
            :if={@overlay[:held]}
            data-testid="run-panel-held"
            class="m-0 flex-none border-t border-(--pb-code-line) bg-(--pb-code-2) px-4 py-1.5 text-[11px] font-medium leading-[1.5] text-(--pb-code-text-muted)"
          >
            {held(@overlay.held)}
          </p>
        </div>
      </KindDrawer.drawer>
    </div>
    """
  end

  attr(:run, :map, required: true)
  attr(:facts, :any, required: true)

  defp head(assigns) do
    ~H"""
    <span
      class="font-['Space_Grotesk'] text-[12.5px] font-bold text-(--pb-code-white)"
      data-testid="run-panel-name"
    >
      {Live.run_name(@run)}
    </span>
    <span
      data-testid="run-panel-state"
      data-state={@run.state}
      class={[
        "inline-flex items-center gap-1.5 rounded-full px-2 py-0.5 text-[10.5px] font-bold",
        chip_class(@run)
      ]}
    >
      <span class={["size-1.5 rounded-full", RunLog.dot(@run).class]} />
      {chip(@run)}
    </span>
    <.async_result :let={facts} assign={@facts}>
      <:loading>
        <span
          class="h-[14px] w-[180px] animate-pulse rounded-[5px] bg-(--pb-code-line)"
          aria-busy="true"
          aria-label={gettext("Loading")}
        />
      </:loading>
      <:failed :let={_reason}>
        <span class="text-[11px] font-medium text-(--pb-code-text-muted)">
          {started_at(@run)}
        </span>
      </:failed>
      <span
        class="text-[11px] font-medium text-(--pb-code-text-muted)"
        data-testid="run-panel-version"
      >
        {version(@run, facts)}
      </span>
      <span
        class="min-w-0 truncate text-[11px] font-medium text-(--pb-code-text-muted)"
        data-testid="run-panel-by"
      >
        {gettext("started by {$who} · {$when}", who: facts.by, when: started_at(@run))}
      </span>
    </.async_result>
    <span class="flex-1" />
    <a
      data-testid="run-panel-open"
      href={Routes.run_path(@run.id)}
      class="flex-none text-[11.5px] font-bold text-(--pb-code-violet) hover:text-(--pb-code-white)"
    >
      {gettext("Open the run")}
    </a>
    """
  end

  defp version(%{sandbox: true}, %{version: nil}), do: gettext("draft, not a version")
  defp version(_run, %{version: n}) when is_integer(n), do: gettext("pinned to v{$n}", n: n)
  defp version(_run, _facts), do: gettext("draft, not a version")

  defp started_at(%{started_at: %DateTime{} = at}), do: Localized.datetime(at, :MMMdHm)
  defp started_at(_run), do: ""

  defp chip(%{state: :succeeded, warned: true, seconds: s}) when is_integer(s),
    do: gettext("Finished with a warning · {$n} s", n: s)

  defp chip(%{state: :succeeded, warned: true}), do: gettext("Finished with a warning")

  defp chip(%{state: :succeeded, seconds: s}) when is_integer(s),
    do: gettext("Finished well · {$n} s", n: s)

  defp chip(%{state: :succeeded}), do: gettext("Finished well")

  defp chip(%{state: :failed, seconds: s}) when is_integer(s),
    do: gettext("Failed · {$n} s", n: s)

  defp chip(%{state: :failed}), do: gettext("Failed")
  defp chip(%{state: :cancelled}), do: gettext("Stopped")
  defp chip(%{state: :skipped}), do: gettext("Skipped: a connection is refused")
  defp chip(%{state: :waiting, waits_for: :person}), do: gettext("Waits for a person")
  defp chip(%{waits_for: {:needs, _what}}), do: gettext("Waits: something is off")
  defp chip(%{state: :waiting, waits_for: :budget}), do: gettext("Waits for room in a budget")

  defp chip(%{state: :waiting, waits_for: :called}),
    do: gettext("Waits for the workflow it runs to end")

  defp chip(%{state: :waiting, waits_for: {:outside, _who}}),
    do: gettext("Waits for an answer from outside")

  defp chip(%{state: :waiting}), do: gettext("Waits for its time")
  defp chip(%{state: state}) when state in [:held, :queued], do: gettext("Waits its turn")
  defp chip(_run), do: gettext("Running")

  defp chip_class(%{state: :succeeded, warned: true}),
    do: "bg-(--pb-code-warning-chip) text-(--pb-code-warning-text)"

  defp chip_class(%{state: :succeeded}),
    do: "bg-(--pb-code-success-chip) text-(--pb-code-success)"

  defp chip_class(%{state: :failed}),
    do: "bg-(--pb-code-danger-chip) text-(--pb-code-danger-text)"

  defp chip_class(%{state: :waiting}),
    do: "bg-(--pb-code-warning-chip) text-(--pb-code-warning-text)"

  defp chip_class(%{state: state}) when state in [:cancelled, :skipped],
    do: "bg-(--pb-code-hover-2) text-(--pb-code-text)"

  defp chip_class(_running), do: "bg-(--pb-code-focus-chip) text-(--pb-code-violet)"

  defp held(%{effects: effects, people: people, models: models}) do
    [
      gettext("In the sandbox"),
      gettext(
        ".input {$count :number}\n.match $count\none {{1 step that changes something was written down, not done}}\n* {{{$count} steps that change something were written down, not done}}",
        count: effects
      ),
      gettext(
        ".input {$count :number}\n.match $count\none {{1 step that asks a person was answered by the sandbox, no card sent}}\n* {{{$count} steps that ask a person were answered by the sandbox, no card sent}}",
        count: people
      ),
      models > 0 && really_called(models),
      gettext("reads, conditions and waits ran as in a real run.")
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(" · ")
  end

  defp really_called(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 step really called its model, which may cost money}}\n* {{{$count} steps really called their models, which may cost money}}",
        count: count
      )

  ## The steps, in the canvas's order

  # Each top group with its steps and the groups inside it, at its place among its parent's steps,
  # then the steps that sit in no group.
  defp rows(%Graph{} = graph) do
    boxed = graph |> Graph.top() |> Enum.flat_map(&group_rows(graph, &1, 0))
    loose = for node <- graph.nodes, is_nil(node.container), do: {:step, node, 0}
    boxed ++ loose
  end

  defp rows(_graph), do: []

  defp group_rows(graph, container, depth) do
    steps = graph |> Graph.nodes_of(container.id) |> Enum.map(&{:node, &1})

    {entries, _shift} =
      graph
      |> Graph.children(container.id)
      |> Enum.sort_by(&(Map.get(&1, :place) || :infinity))
      |> Enum.reduce({steps, 0}, fn child, {entries, shift} ->
        at =
          case Map.get(child, :place) do
            place when is_integer(place) -> min(place + shift, length(entries))
            _none -> length(entries)
          end

        {List.insert_at(entries, at, {:group, child}), shift + 1}
      end)

    inner =
      Enum.flat_map(entries, fn
        {:node, node} -> [{:step, node, depth + 1}]
        {:group, child} -> group_rows(graph, child, depth + 1)
      end)

    [{:group, container, depth} | inner]
  end

  attr(:row, :any, required: true)
  attr(:overlay, :map, required: true)
  attr(:chosen, :string, default: nil)
  attr(:myself, :any, required: true)

  defp row(%{row: {:group, container, depth}} = assigns) do
    assigns = assign(assigns, container: container, depth: depth)

    ~H"""
    <p
      class="m-0 truncate px-3 pb-0.5 pt-2 font-['Space_Grotesk'] text-[10px] font-bold uppercase tracking-[0.08em] text-(--pb-code-text-faint)"
      style={"padding-left:#{12 + @depth * 12}px"}
      data-testid="run-panel-group"
      data-group={@container.id}
    >
      {@container.label}
    </p>
    """
  end

  defp row(%{row: {:step, node, depth}} = assigns) do
    state = Map.get(assigns.overlay[:steps] || %{}, node.id, :not_reached)
    ran = Map.get(assigns.overlay[:ran] || %{}, node.id)

    assigns =
      assign(assigns,
        node: node,
        depth: depth,
        dot: Nodes.dot_of(state),
        time: ran && ran.time,
        chosen?: node.id == assigns.chosen
      )

    ~H"""
    <button
      type="button"
      id={"automation-run-panel-step-#{@node.id}"}
      phx-click="choose"
      phx-value-id={@node.id}
      phx-target={@myself}
      data-testid="run-panel-step"
      data-step={@node.id}
      data-state={@dot.state}
      aria-current={@chosen? && "true"}
      style={"padding-left:#{12 + @depth * 12}px"}
      class={[
        "flex w-full items-center gap-2 py-1.5 pr-3 text-left text-[12px] font-semibold focus-visible:outline-2 focus-visible:outline-(--pb-code-focus)",
        (@chosen? && "bg-(--pb-code-chosen) text-(--pb-code-white)") ||
          "text-(--pb-code-text) hover:bg-(--pb-code-hover-3)"
      ]}
    >
      <span class={["size-2 flex-none rounded-full", @dot.class]} />
      <span class="min-w-0 flex-1 truncate">{@node.label}</span>
      <span
        :if={@time}
        class="flex-none font-['JetBrains_Mono',monospace] text-[10.5px] text-(--pb-code-text-dim)"
      >
        {@time}
      </span>
    </button>
    """
  end

  attr(:node, :any, default: nil)
  attr(:tab, :string, required: true)
  attr(:myself, :any, required: true)

  defp step_head(assigns) do
    ~H"""
    <div class="flex flex-none items-center gap-3 border-b border-(--pb-code-line) px-4 py-2">
      <span class="min-w-0 flex-1 truncate font-['Space_Grotesk'] text-[11px] font-bold text-(--pb-code-success)">
        {(@node && @node.label) || gettext("Nothing chosen")}
      </span>
      <div :if={@node} class="flex rounded-[9px] bg-(--pb-code-tabs) p-[3px]" role="tablist">
        <button
          :for={{key, label} <- tabs()}
          type="button"
          role="tab"
          id={"automation-run-panel-tab-#{key}"}
          aria-selected={to_string(@tab == key)}
          phx-click="tab"
          phx-value-tab={key}
          phx-target={@myself}
          class={[
            "h-[24px] rounded-[7px] px-[11px] font-['Space_Grotesk'] text-[11px] font-bold",
            (@tab == key && "bg-(--pb-code-tab-on) text-(--pb-code-white)") ||
              "text-(--pb-code-text-dim) hover:text-(--pb-code-white)"
          ]}
        >
          {label}
        </button>
      </div>
    </div>
    """
  end

  defp tabs do
    [
      {"settings", gettext("Settings")},
      {"input", gettext("Input")},
      {"output", gettext("Output")},
      {"log", gettext("Log")}
    ]
  end

  attr(:id, :string, required: true)
  attr(:tab, :string, required: true)
  attr(:node, :any, required: true)
  attr(:details, :any, default: nil)
  attr(:ran, :map, default: nil)
  attr(:writable?, :boolean, default: false)
  attr(:findings, :list, default: [])
  attr(:said, :string, default: nil)
  attr(:round, :integer, default: 0)
  attr(:myself, :any, required: true)

  defp tab_body(%{tab: "settings"} = assigns) do
    ~H"""
    <div
      class="flex min-h-0 flex-1 flex-col"
      data-testid="run-panel-settings"
      data-writable={to_string(@writable?)}
    >
      <p
        :if={not @writable?}
        class="m-0 flex-none border-b border-(--pb-code-line) px-4 py-1.5 text-[10.5px] font-medium text-(--pb-code-text-muted)"
      >
        {gettext("Read only on this page.")}
      </p>
      <KindCode.box
        id={"#{@id}-settings-#{@node.id}"}
        text={Code.settings_code(@node)}
        language="json"
        submit={@writable? && "settings_apply"}
        target={@myself}
        fields={%{"step" => @node.id}}
        findings={@findings}
        said={@said}
        round={@round}
        label={gettext("The step's settings")}
      />
    </div>
    """
  end

  defp tab_body(%{ran: nil} = assigns) do
    ~H"""
    <p
      class="m-0 px-4 py-6 text-center text-[12px] font-medium text-(--pb-code-text-muted)"
      data-testid="run-panel-not-reached"
    >
      {gettext("This run did not reach this step.")}
    </p>
    """
  end

  defp tab_body(assigns) do
    ~H"""
    <div class="flex min-h-0 flex-1 flex-col" data-testid={"run-panel-#{@tab}"}>
      <.async_result :let={details} assign={@details}>
        <:loading>
          <div
            class="flex flex-1 flex-col gap-2 px-4 py-3"
            aria-busy="true"
            aria-label={gettext("Loading")}
            data-testid="run-panel-loading"
          >
            <span
              :for={width <- ~w(w-[62%] w-[48%] w-[74%] w-[40%] w-[56%])}
              class={["h-[12px] animate-pulse rounded-[4px] bg-(--pb-code-line)", width]}
            />
          </div>
        </:loading>
        <:failed :let={_reason}>
          <p
            role="alert"
            class="m-0 px-4 py-6 text-center text-[12px] font-semibold text-(--pb-code-danger-text)"
          >
            {gettext("This part could not be read.")}
          </p>
        </:failed>
        <.detail id={@id} tab={@tab} details={details} />
      </.async_result>
    </div>
    """
  end

  attr(:id, :string, required: true)
  attr(:tab, :string, required: true)
  attr(:details, :map, required: true)

  defp detail(%{tab: "log"} = assigns) do
    ~H"""
    <ol class="m-0 flex min-h-0 flex-1 list-none flex-col gap-0.5 overflow-y-auto px-3 py-2">
      <li
        :if={@details.log == []}
        class="px-1 py-2 text-[12px] font-medium text-(--pb-code-text-muted)"
      >
        {gettext("No lines yet.")}
      </li>
      <li
        :for={line <- @details.log}
        class="flex items-start gap-2.5 rounded-[7px] px-1 py-1 text-[11.5px] text-(--pb-code-text-log)"
        data-testid="run-panel-log-line"
      >
        <span class="font-['JetBrains_Mono',monospace] text-[10.5px] text-(--pb-code-text-dim)">
          {SiteClock.text(line.at, "%H:%M:%S")}
        </span>
        <span class={["mt-1.5 size-1.5 flex-none rounded-full", RunParts.dot(line.kind)]} />
        <span class="min-w-0 flex-1 font-medium">{line.message}</span>
      </li>
    </ol>
    """
  end

  defp detail(assigns) do
    text = Map.fetch!(assigns.details, String.to_existing_atom(assigns.tab))
    assigns = assign(assigns, :text, text)

    ~H"""
    <p
      :if={is_nil(@text)}
      class="m-0 px-4 py-6 text-center text-[12px] font-medium text-(--pb-code-text-muted)"
    >
      {(@tab == "input" && gettext("It has not received anything yet.")) || gettext("Nothing yet.")}
    </p>
    <KindCode.box
      :if={@text}
      id={"#{@id}-#{@tab}"}
      text={@text}
      language="json"
      label={
        (@tab == "input" && gettext("What the step received")) || gettext("What the step handed on")
      }
    />
    """
  end
end

defmodule MishkaAutomationWeb.Builder.RunLog.Level do
  @moduledoc """
  What the top bar's Level chip opens (#33): the workflow's autonomy level and what it means here:

    * its title (`MishkaAutomationWeb.Builder.Live.level_title/1`) and the rule of levels;
    * "At level N this workflow": what the engine does with each kind of step at its level
      (`MishkaAutomationWeb.Trust.Rules.kinds/0`, and a step of a risk class), in the words of the
      Trust page (`MishkaAutomationWeb.Trust.Parts.cell_word/1`), one list for each;
    * "Steps here that will ask": the steps of the draft whose type asks at this level, with why
      (`MishkaAutomationWeb.Builder.Guard.held/3`, `with_outside/2`);
    * the newest three entries of its level history (one read, async);
    * "Lower it", for a publisher of its project (`meta.may_lower?`): the Trust tab's form
      (`MishkaAutomation.Workflow.Page.LowerForm`) right in the drawer. Once it lowers the
      workflow, the drawer reads the history again, the page hears the new level
      (`{:automation_level, level}`, so the chip follows) and a toast says so;
    * the way to the Trust tab, where the whole history is kept.

  Automation records no evidence toward a higher level yet, so the drawer draws none.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.Builder.{Document, Guard, Live, Parts, TriggerPart}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Workflow.Parts, as: WorkflowParts

  @doc "The drawer shows the level to a page that watches too; only Lower it asks who edits."
  @spec watching?() :: boolean()
  def watching?, do: true
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomationWeb.Trust.Parts, as: TrustParts
  alias MishkaAutomationWeb.Trust.Rules
  alias MishkaAutomationWeb.Workflow.Tabs.Trust
  alias MishkaCmsBuilderWeb.Live.KindHost
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.{Panel, Windows}
  alias MishkaGervaz.UIAdapters.Tailwind
  alias Phoenix.LiveView.JS

  @cells [:run, :after, :unsure, :wait]

  @impl true
  def mount(socket),
    do:
      {:ok, assign(socket, lowering?: false, round: 0, read_for: nil, facts: %{}, facts_for: nil)}

  @impl true
  def update(%{saved: %{level: level}}, socket) do
    send(self(), {:automation_level, level})
    KindHost.flash(:info, gettext("The level is {$n} now.", n: level))

    new_socket =
      socket
      |> assign(lowering?: false, read_for: nil)
      |> update(:round, &(&1 + 1))
      |> history(level)

    {:ok, new_socket}
  end

  def update(%{lowering?: lowering?}, socket), do: {:ok, assign(socket, :lowering?, lowering?)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> facts()
      |> history(Live.level(assigns))

    {:ok, new_socket}
  end

  # What each step does is read again only when a step changed: a step that calls a tool of an
  # outside server costs a query (`Guard.facts/3`).
  defp facts(%{assigns: %{session: %{document: %{nodes: nodes}}, facts_for: nodes}} = socket),
    do: socket

  defp facts(%{assigns: %{session: %{document: %{nodes: nodes}} = session}} = socket) do
    site_id = (session.meta || %{})[:site_id] || session.site_id

    facts =
      for node <- nodes,
          not TriggerPart.trigger?(node),
          into: %{},
          do: {node.id, Guard.facts(info(node.type), node.data, site_id)}

    outside =
      session.document |> Document.to_draft() |> Guard.outside(site_id, session.resource_id)

    assign(socket, facts: facts, outside: outside, facts_for: nodes)
  end

  defp facts(socket), do: socket

  # The history is read once per level the drawer shows: when it opens and after a lowering.
  defp history(%{assigns: %{read_for: level}} = socket, level), do: socket

  defp history(socket, level) do
    session = socket.assigns.session
    actor = socket.assigns.current_user
    site = (session.meta || %{})[:site_id] || session.site_id
    newest = Ash.Query.limit(MishkaAutomation.LevelChange, 3)

    socket
    |> assign(:read_for, level)
    |> MishkaGervaz.Messages.assign_async(:history, fn ->
      case MishkaAutomation.level_history(session.resource_id,
             actor: actor,
             tenant: site,
             query: newest,
             load: [:by_text]
           ) do
        {:ok, rows} -> {:ok, %{history: rows}}
        {:error, reason} -> {:error, reason}
      end
    end)
  end

  @impl true
  def handle_event("lower", _params, socket) do
    new_socket =
      Parts.if_editing(socket, socket.assigns.session.token, fn socket ->
        socket
        |> assign(:lowering?, true)
        |> update(:round, &(&1 + 1))
      end)

    {:noreply, new_socket}
  end

  def handle_event("lower_cancel", _params, socket),
    do: {:noreply, before_loss(socket)}

  defp before_loss(%{assigns: %{id: window}} = socket) do
    Windows.before_loss(socket, gettext("What you typed here is lost."), fn page ->
      send_update(__MODULE__, id: window, lowering?: false)
      page
    end)
  end

  @impl true
  def render(assigns) do
    level = Live.level(assigns) || 1

    assigns =
      assign(assigns,
        level: level,
        column: column(level),
        asking: asking(assigns.session.document, assigns.facts, assigns.outside, level),
        may_lower?: (assigns.session.meta || %{})[:may_lower?] == true,
        form_id: "#{assigns.id}-lower-#{assigns.round}"
      )

    ~H"""
    <div id={@id} data-testid="builder-level" data-level={@level} class="flex flex-col gap-4 p-5">
      <div class="flex items-center justify-between gap-3">
        <h2 class={["m-0 text-[16px] font-semibold text-(--pb-ink)", Components.space_font()]}>
          {Live.level_title(assigns)}
        </h2>
        <button
          type="button"
          phx-click={KindHost.leave_window()}
          class="h-8 rounded-[9px] border border-(--pb-border) px-3 text-[11.5px] font-bold"
        >
          {gettext("Close")}
        </button>
      </div>
      <p class="m-0 -mt-2 text-[12.5px] font-medium text-(--pb-text-hint)">
        {gettext("The level says what a run may do alone. A step can be stricter, never looser.")}
      </p>

      <section data-testid="builder-level-may">
        <h3 class="m-0 mb-2 text-[13px] font-bold text-(--pb-ink)">
          {gettext("At level {$n} this workflow", n: @level)}
        </h3>
        <div class="flex flex-col gap-2">
          <div
            :for={{cell, kinds} <- @column}
            class="rounded-[12px] border border-(--pb-border) px-3 py-2.5"
            data-testid="builder-level-way"
            data-way={cell}
          >
            <p
              class={["m-0 flex items-center gap-1.5 text-[12px] font-bold", cell_tone(cell)]}
              title={TrustParts.cell_title(cell)}
            >
              <Components.glyph name={cell_icon(cell)} size={14} />
              {TrustParts.cell_word(cell)}
            </p>
            <ul class="m-0 mt-1 flex list-none flex-wrap gap-1.5 p-0">
              <li
                :for={kind <- kinds}
                class="rounded-[8px] bg-(--pb-hover) px-2 py-0.5 text-[11.5px] font-semibold text-(--pb-text-2)"
              >
                {kind}
              </li>
            </ul>
          </div>
        </div>
      </section>

      <section data-testid="builder-level-asking">
        <h3 class="m-0 mb-2 text-[13px] font-bold text-(--pb-ink)">
          {gettext("Steps here that will ask")}
        </h3>
        <p :if={@asking == []} class="m-0 text-[12px] font-medium text-(--pb-text-hint)">
          {gettext("None. At this level every step of the draft runs alone.")}
        </p>
        <ul class="m-0 flex list-none flex-col gap-1.5 p-0">
          <li
            :for={{node, way, reason} <- @asking}
            class="flex items-start gap-2 rounded-[10px] border border-(--pb-border) px-3 py-2"
            data-testid="builder-level-asking-step"
            data-step={node.id}
            data-way={way}
          >
            <Components.glyph
              name={(way == :person && "user") || "shield"}
              size={14}
              class="mt-0.5 flex-none text-(--pb-warning-6)"
            />
            <span class="min-w-0 flex-1">
              <span class="block truncate text-[12.5px] font-bold text-(--pb-ink)">{node.label}</span>
              <span class="block text-[11.5px] font-medium text-(--pb-text-hint)">{reason}</span>
            </span>
          </li>
        </ul>
      </section>

      <section data-testid="builder-level-history">
        <h3 class="m-0 mb-2 text-[13px] font-bold text-(--pb-ink)">{gettext("Level history")}</h3>
        <Panel.panel :let={history} async={@history} key={:history} rows={2}>
          <p :if={history == []} class="m-0 text-[12px] font-medium text-(--pb-text-hint)">
            {gettext("No change yet.")}
          </p>
          <ol class="m-0 flex list-none flex-col gap-1.5 p-0">
            <li
              :for={entry <- history}
              class="flex items-start gap-2.5 rounded-[10px] border border-(--pb-border) px-3 py-2"
              data-testid="builder-level-history-entry"
            >
              <span class={["mt-[5px] size-2 flex-none rounded-full", Trust.entry_dot(entry)]} />
              <span class="min-w-0 flex-auto">
                <span class="block text-[12px] font-bold text-(--pb-ink)">
                  {Trust.entry_title(entry)}
                </span>
                <span class="block text-[11px] font-medium text-(--pb-text-hint)">
                  {Trust.entry_note(entry, @current_user && @current_user.id)}
                </span>
              </span>
              <span class={["text-[10.5px] text-(--pb-text-3)", Components.mono_font()]}>
                {Localized.date(entry.inserted_at, :MMMd)}
              </span>
            </li>
          </ol>
        </Panel.panel>
      </section>

      <section :if={@may_lower?} data-testid="builder-level-lower">
        <p :if={@level == 1} class="m-0 text-[12px] font-medium text-(--pb-text-hint)">
          {gettext("It is already at level 1, the lowest.")}
        </p>
        <Components.action_button
          :if={@level > 1 and not @lowering?}
          phx-click="lower"
          phx-target={@myself}
          data-testid="builder-level-lower-open"
        >
          {gettext("Lower it")}
        </Components.action_button>
        <div
          :if={@level > 1 and @lowering?}
          class="rounded-[12px] border border-(--pb-border) p-3"
          data-testid="builder-level-lower-form"
        >
          <p class="m-0 mb-2 text-[12px] font-medium text-(--pb-text-hint)">
            {gettext("It takes effect at once. Going up again takes good runs and a person's yes.")}
          </p>
          <Parts.form_ground>
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id={@form_id}
              resource={MishkaAutomation.Workflow.Page.LowerForm}
              current_user={@current_user}
              submit={:external}
              notify_dirty
              defaults={
                Map.merge(
                  WorkflowParts.lower_defaults(%{id: @session.resource_id, level: @level}),
                  %{token: @session.token, notify: {__MODULE__, @id}}
                )
              }
            />
          </Parts.form_ground>
          <div class="mt-3 flex justify-end gap-2">
            <button
              type="button"
              phx-click={@id |> Windows.send_typing() |> JS.push("lower_cancel", target: @myself)}
              data-testid="builder-level-lower-cancel"
              class="h-9 rounded-[10px] border border-(--pb-border) bg-(--pb-float) px-3 text-[12px] font-bold text-(--pb-text-2) hover:bg-(--pb-subtle)"
            >
              {gettext("Cancel")}
            </button>
            <button
              type="submit"
              form={@form_id <> "-form"}
              data-testid="builder-level-lower-save"
              class={[
                "inline-flex h-9 items-center gap-2 rounded-[10px] bg-[linear-gradient(140deg,var(--pb-focus-from-2),var(--pb-focus))] px-4 text-[12.5px] font-bold text-(--pb-on-signal) hover:opacity-95",
                Tailwind.working_class()
              ]}
            >
              <Tailwind.working label={gettext("Lowering…")}>
                {gettext("Lower the level")}
              </Tailwind.working>
            </button>
          </div>
        </div>
      </section>

      <a
        data-testid="builder-level-trust"
        href={Routes.workflow_path(@session.resource_id, "trust")}
        class="text-[12.5px] font-bold text-(--pb-focus)"
      >
        {gettext("Open the Trust tab")}
      </a>
    </div>
    """
  end

  # The kinds of step, by what the engine does with each at `level`.
  defp column(level) do
    risk = %{name: gettext("A step of a risk class"), cells: Gate.cells("risk")}

    grouped =
      Enum.group_by(Rules.kinds() ++ [risk], &Enum.at(&1.cells, level - 1), & &1.name)

    for cell <- @cells, kinds = Map.get(grouped, cell, []), kinds != [], do: {cell, kinds}
  end

  # The steps of the draft that ask at `level`, or are always a person's, with why.
  defp asking(%{nodes: nodes}, facts, outside, level) do
    for node <- nodes,
        not TriggerPart.trigger?(node),
        {way, reason} =
          level
          |> Guard.held(info(node.type), facts[node.id])
          |> Guard.with_outside(outside[node.id]),
        way in [:asks, :person],
        do: {node, way, reason}
  end

  defp asking(_document, _facts, _outside, _level), do: []

  defp info(type) when is_binary(type) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> module.info()
      :error -> nil
    end
  end

  defp info(_type), do: nil

  defp cell_icon(cell) when cell in [:run, :after], do: "check"
  defp cell_icon(_waits), do: "user"

  defp cell_tone(cell) when cell in [:run, :after], do: "text-(--pb-success)"
  defp cell_tone(_waits), do: "text-(--pb-warning-6)"
end
