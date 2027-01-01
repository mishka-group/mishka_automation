# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Findings do
  @moduledoc """
  "Findings" on Checks and learning (#337, design board Checks): what the checks found on live runs
  (`MishkaAutomation.Finding`, its `:check_findings` table), what is new, known or fixed, or all of it. A
  finding opens a drawer, where a person marks it as known with a reason, makes a known one block again,
  or asks a second person about one of a security check.

  The section of the tab Findings (`MishkaAutomationWeb.Checks.Section`). It reads these parameters of
  the address:

    * `findings`: `new`, `known`, `fixed` or `all`; `new` for any other word;
    * `check` (a check's name), `pack` (its key) and `workflow` (its id): what the list is kept to, each
      a chip whose × takes it away and leaves the view as it is. A view keeps the chips;
    * `finding` (its id): the one whose drawer is open. A press puts it there, and the address opens it
      again, whatever became of it.

  On New with no chip a line says how many new ones keep how many runs from going on. A master on All
  sites sees every site's, each with its site.

  The counts are of what the list is kept to. They are read off the paint, one query, again when a
  finding moves or the list is kept to something else; the rows follow by themselves. One query more asks
  whether any step was checked, when there is no finding at all.

  ## Test ids

  `checks-findings`, `checks-findings-view-<new|known|fixed|all>`, `checks-findings-gate` (`data-state`),
  `checks-findings-check`, `checks-findings-pack`, `checks-findings-workflow`, `checks-findings-closed`,
  `checks-findings-unchecked`; the drawer's in `MishkaAutomationWeb.Checks.FindingDrawer`, the rows' in
  `MishkaAutomationWeb.Templates.CheckFindings`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Evals.Candidates
  alias MishkaAutomation.Evals.Findings, as: FindingRows
  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.{Finding, People, Scope, StepCheck, Topics, Workflow}
  alias MishkaAutomationWeb.Checks.{FindingDrawer, FormWindow, Section, Words}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaGervaz.Table.Web.Live, as: Table
  alias MishkaGervaz.Toast

  @drawer "checks-findings-drawer"
  @views ~w(new known fixed all)
  @chips ~w(check pack workflow)
  @reads ["admin:dashboard:automation:workflow"]

  @doc "What it hears beside the page's own topics: a finding that moved."
  @spec topics(String.t()) :: [String.t()]
  def topics(site_id), do: Topics.findings(site_id)

  @doc "Whether `actor` may read what checks found: a part of a workflow's runs."
  @spec reads?(map()) :: boolean()
  def reads?(actor), do: AccessPermissions.match?(actor, %{}, permissions: @reads)

  @doc "Whether the Undo of a message is its own."
  @spec undoes?(term()) :: boolean()
  def undoes?(undo), do: match?({:finding, _action, _id, _params}, undo)

  @doc "Where the rows of its table send their presses: this section, not the page."
  @spec target() :: String.t()
  def target, do: "#checks-findings-section"

  @impl true
  def mount(socket),
    do:
      {:ok,
       assign(socket,
         counts: nil,
         checked?: nil,
         failed?: false,
         refresh_due: nil,
         open: nil,
         finding: nil,
         address: nil,
         pack: nil,
         workflow: nil,
         names: %{}
       )}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(%{context: %{params: params} = context} = assigns, socket) do
    before = kept(socket)

    new_socket =
      socket
      |> assign(id: assigns.id, context: context)
      |> assign(view: view(params["findings"]), check: word(params["check"], 160))
      |> assign(may?: reads?(context.actor))
      |> kept_to(word(params["pack"], 120), Helpers.uuid(params["workflow"]))
      |> counted_anew(before)
      |> first()
      |> opened(Helpers.uuid(params["finding"]))

    {:ok, new_socket}
  end

  defp view(name), do: Enum.find(@views, "new", &(&1 == name))

  defp word(given, most) when is_binary(given) and given != "", do: String.slice(given, 0, most)
  defp word(_none, _most), do: nil

  # The pack and the workflow it is kept to, and their names, as the person may read them.
  defp kept_to(%{assigns: %{pack: pack, workflow: id}} = socket, pack, id), do: socket

  defp kept_to(socket, nil, nil), do: assign(socket, pack: nil, workflow: nil, names: %{})

  defp kept_to(%{assigns: %{context: %{actor: actor, site_id: site_id}}} = socket, pack, id) do
    socket
    |> assign(pack: pack, workflow: id, names: %{})
    |> MishkaGervaz.Messages.start_async(:names, fn ->
      names = %{pack: pack && pack_name(pack, site_id), workflow: id && name(id, actor, site_id)}
      {{pack, id}, names}
    end)
  end

  defp pack_name(key, nil), do: named_pack(Packs.brought([key]), key)
  defp pack_name(key, site_id), do: named_pack(Packs.fetch([key], site_id), key)

  defp named_pack(packs, key), do: packs[key] && packs[key].name

  defp name(id, actor, site_id) do
    action = if Scope.master?(actor), do: :read_any, else: :read

    Workflow
    |> Ash.Query.for_read(action, %{}, Scope.opts(actor, site_id))
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id, :name])
    |> Ash.read_one!()
    |> then(&(&1 && &1.name))
  end

  # The address names another finding than before: its drawer opens, once the page is connected, and
  # closes when it names none (the browser's Back).
  defp opened(%{assigns: %{address: id}} = socket, id), do: socket

  defp opened(%{assigns: %{may?: may?, open: open}} = socket, id) do
    case connected?(socket) and may? do
      true -> socket |> assign(:address, id) |> follow(open, id)
      false -> socket
    end
  end

  defp follow(socket, open, open), do: socket

  defp follow(socket, _open, nil) do
    Section.window(:close, @drawer)
    assign(socket, :open, nil)
  end

  defp follow(socket, _open, id), do: open(socket, id)

  defp open(socket, id) do
    Section.drawer(@drawer)
    socket |> assign(open: id, finding: nil) |> finding(id)
  end

  defp first(%{assigns: %{may?: false}} = socket), do: socket

  defp first(socket), do: Section.first(socket, &read/1)

  # What the list is kept to, as the counts' read takes it.
  defp kept(%{assigns: assigns}),
    do: %{check: assigns[:check], pack: assigns.pack, workflow_id: assigns.workflow}

  defp chipped?(%{check: nil, pack: nil, workflow: nil}), do: false
  defp chipped?(_kept), do: true

  # The list is kept to something else than `before`: counted again. The first count is `first/1`'s.
  defp counted_anew(%{assigns: %{started?: true}} = socket, before) do
    case kept(socket) do
      ^before -> socket
      _other -> refresh(socket, now: true)
    end
  end

  defp counted_anew(socket, _before), do: socket

  # The numbers of the views and how many runs the new ones keep, as the person may read them; with
  # none at all, whether anything was checked.
  defp read(%{assigns: %{context: %{actor: actor, site_id: site_id}}} = socket) do
    kept = kept(socket)
    any? = chipped?(socket.assigns)

    fn ->
      counts = FindingRows.views(actor, site_id, kept)
      %{counts: counts, checked?: any? or counts.all > 0 or checked?(site_id)}
    end
  end

  defp checked?(nil), do: true
  defp checked?(site_id), do: Ash.exists?(StepCheck, tenant: site_id, authorize?: false)

  ## What it hears

  defp heard(%{assigns: %{may?: false}} = socket, _message), do: socket
  defp heard(socket, {:moved, :all}), do: socket |> refresh(now: true) |> again()

  defp heard(%{assigns: %{context: %{site_id: site_id}}} = socket, {:moved, topics}) do
    case is_nil(site_id) or Section.moved?(topics, topics(site_id)) do
      true -> socket |> refresh() |> again()
      false -> socket
    end
  end

  defp heard(%{assigns: %{refresh_due: due}} = socket, :refresh_due) when is_reference(due),
    do: Refresh.due(socket, &read/1)

  # The drawer closed, so the address names no finding any more.
  defp heard(%{assigns: %{open: id}} = socket, {:closed, @drawer}) when is_binary(id) do
    Section.go_page(%{"finding" => nil})
    assign(socket, :open, nil)
  end

  defp heard(socket, {:answer, "finding_know", %{"id" => id, "reason" => why}}),
    do: changed(socket, id, :know, %{why: why})

  defp heard(socket, {:answer, "finding_ask", %{"id" => id, "reason" => why}}),
    do: changed(socket, id, :ask_known, %{why: why})

  defp heard(socket, {:toast_undo, {:finding, action, id, params}}),
    do: changed(socket, id, action, params)

  defp heard(socket, _message), do: socket

  defp refresh(socket, opts \\ []), do: Refresh.refresh(socket, &read/1, opts)

  # The finding that is open is read again with the counts.
  defp again(%{assigns: %{open: nil}} = socket), do: socket
  defp again(%{assigns: %{open: id}} = socket), do: finding(socket, id)

  defp finding(%{assigns: %{context: %{actor: actor, site_id: site_id}}} = socket, id),
    do:
      MishkaGervaz.Messages.start_async(socket, :finding, fn -> {id, one(id, actor, site_id)} end)

  defp one(id, actor, site_id) do
    Finding
    |> Ash.Query.for_read(Scope.action(actor, :rows), %{seen: :any}, Scope.opts(actor, site_id))
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.load(asked_by: [:name, :email])
    |> Ash.read_one!()
    |> named(actor)
    |> exampled(actor)
  end

  defp exampled(nil, _actor), do: nil

  defp exampled(finding, actor),
    do: Ash.Resource.put_metadata(finding, :example, Candidates.about(finding, actor))

  # Who called it known and who asked, as the reader may name them.
  defp named(nil, _actor), do: nil

  defp named(finding, actor) do
    [known_by] = People.names([finding], :known_by, actor)
    [asked_by] = People.names([finding], :asked_by, actor)
    Ash.Resource.put_metadata(finding, :names, %{known_by: known_by, asked_by: asked_by})
  end

  defp changed(%{assigns: %{context: %{actor: actor}}} = socket, id, action, params) do
    with %Finding{} = finding <- held(socket, id),
         {:ok, done} <- Scope.update(finding, action, params, actor) do
      said(action, finding, done)
    else
      nil -> Toast.send_toast(:error, gettext("This finding is not there any more."))
      {:error, error} -> Toast.send_toast(:error, FormWindow.sentence(error))
    end

    socket |> refresh(now: true) |> again()
  end

  # The one the drawer shows, or, for an Undo after it closed, read again.
  defp held(%{assigns: %{finding: %{id: id} = finding}}, id), do: finding

  defp held(%{assigns: %{context: %{actor: actor, site_id: site_id}}}, id),
    do: one(id, actor, site_id)

  defp said(:know, finding, done),
    do:
      Toast.send_toast(:ok, known(done.__metadata__[:released]),
        undo: {:finding, :block_again, finding.id, %{}}
      )

  defp said(:block_again, finding, _done),
    do:
      Toast.send_toast(
        :info,
        gettext("It counts as new again, and keeps the next run that meets it from going on."),
        undo: {:finding, :know, finding.id, %{why: finding.known_why}}
      )

  defp said(:ask_known, _finding, _done),
    do:
      Toast.send_toast(
        :info,
        gettext(
          "A second person was asked, on a card in Decisions. It keeps blocking until they agree."
        )
      )

  defp known(:released), do: gettext("Marked as known. Its run goes on.")

  defp known(:waits),
    do:
      gettext(
        "Marked as known. Its run still waits: something else is new, or somebody else answers it."
      )

  defp known(_nothing), do: gettext("Marked as known. It blocks nothing now.")

  ## What is pressed

  @impl true
  def handle_event("finding_open", %{"id" => id}, socket) do
    {:noreply, socket |> open(id) |> Section.go(%{"finding" => id})}
  end

  def handle_event("findings", %{"view" => view}, socket),
    do: {:noreply, Section.go(socket, %{"findings" => view})}

  def handle_event("every", _params, socket),
    do: {:noreply, Section.go(socket, Map.from_keys(@chips, nil))}

  def handle_event("know", _params, %{assigns: %{finding: %{} = finding}} = socket),
    do:
      {:noreply, Section.ask(socket, FindingDrawer.know(), "finding_know", %{"id" => finding.id})}

  def handle_event("ask", _params, %{assigns: %{finding: %{} = finding}} = socket),
    do: {:noreply, Section.ask(socket, FindingDrawer.ask(), "finding_ask", %{"id" => finding.id})}

  def handle_event("example", _params, %{assigns: %{finding: %{} = finding}} = socket) do
    case Candidates.of_finding(finding, socket.assigns.context.actor) do
      {:ok, suite} ->
        Toast.send_toast(
          :ok,
          gettext(
            "Its run waits to be read. Say there what a good answer is, and it is an example."
          ),
          navigate: Routes.eval_suite_path(suite.id),
          link_label: gettext("Read it")
        )

      :none ->
        Toast.send_toast(:info, gettext("Its run can't be made an example any more."))
    end

    {:noreply, again(socket)}
  end

  def handle_event("block", _params, %{assigns: %{finding: %{} = finding}} = socket),
    do: {:noreply, changed(socket, finding.id, :block_again, %{})}

  def handle_event("retry", _params, socket),
    do: {:noreply, socket |> assign(failed?: false) |> refresh(now: true)}

  def handle_event(_press, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:refresh, {:ok, read}, socket),
    do: {:noreply, socket |> assign(read) |> assign(failed?: false) |> Refresh.refreshed(&read/1)}

  def handle_async(:refresh, {:exit, _reason}, socket),
    do: {:noreply, socket |> assign(failed?: true) |> Refresh.refreshed(&read/1)}

  def handle_async(:finding, {:ok, {id, finding}}, %{assigns: %{open: id}} = socket),
    do: {:noreply, assign(socket, :finding, finding || :gone)}

  def handle_async(:finding, {:ok, _of_another}, socket), do: {:noreply, socket}

  def handle_async(:finding, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, :finding, :gone)}

  def handle_async(
        :names,
        {:ok, {{pack, id}, names}},
        %{assigns: %{pack: pack, workflow: id}} = socket
      ),
      do: {:noreply, assign(socket, :names, names)}

  def handle_async(:names, _of_another, socket), do: {:noreply, socket}

  ## What it shows

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :chips, chips(assigns, assigns.names))

    ~H"""
    <div id="checks-findings-section">
      <Section.card id="findings" data-testid="checks-findings">
        <Section.head title={gettext("Findings")}>
          <:sub>
            {gettext("What a check found on a run. Press one to see the check, the step and the run.")}
          </:sub>
          <Components.segmented
            :if={@may?}
            label={gettext("Which findings")}
            value={@view}
            options={views(@counts, @context)}
            testid="checks-findings-view"
          />
        </Section.head>
        <div :if={@may? and @chips != []} class="mt-3 flex max-w-full flex-wrap gap-2">
          <Section.only
            :for={{key, text, title} <- @chips}
            to={Section.path(@context, %{key => nil})}
            title={title}
            testid={"checks-findings-" <> key}
          >
            {text}
          </Section.only>
        </div>
        <p
          :if={!@may?}
          class="m-0 mt-3 text-[13px] font-medium text-[#5c5a54]"
          data-testid="checks-findings-closed"
        >
          {Words.closed()}
        </p>
        <Section.failed
          :if={@may? and @failed? and is_nil(@counts)}
          title={gettext("The findings could not be counted")}
          target={@myself}
          testid="checks-findings-error"
        />
        <.gate
          :if={@may? and @counts != nil and @checked? and @view == "new" and @chips == []}
          counts={@counts}
        />
        <Components.list_state
          :if={@may? and @checked? == false}
          status={:empty}
          title={gettext("No step is checked yet")}
          text={gettext("Pick a pack on a step in the builder. What its checks find comes here.")}
          testid="checks-findings-unchecked"
        >
          <:action>
            <Components.action_button navigate={Routes.workflows_path()}>
              {gettext("Open Workflows")}
            </Components.action_button>
          </:action>
        </Components.list_state>
        <div :if={@may? and @checked? != false} class="mt-3">
          <.live_component
            module={Table}
            id="check-findings"
            resource={Finding}
            current_user={@context.actor}
            url_state={filters(@view, kept(%{assigns: assigns}))}
          />
        </div>
      </Section.card>
      <FindingDrawer.drawer
        id="checks-findings-drawer"
        finding={@finding}
        context={@context}
        may?={may_mark?(@finding, @context.actor)}
        myself={@myself}
      />
    </div>
    """
  end

  # All, in the table's own word: over ones too.
  defp filters(view, %{check: check, pack: pack, workflow_id: workflow}),
    do: %{
      filters: %{
        seen: if(view == "all", do: "any", else: view),
        check: check,
        pack: pack,
        workflow: workflow
      }
    }

  defp chips(%{check: check, pack: pack, workflow: workflow}, names) do
    [
      check &&
        {"check", gettext("Check: {$check}", check: check), gettext("Show every check again")},
      pack &&
        {"pack", gettext("Pack: {$pack}", pack: names[:pack] || gettext("one pack")),
         gettext("Show every pack again")},
      workflow &&
        {"workflow",
         gettext("Workflow: {$workflow}", workflow: names[:workflow] || gettext("one workflow")),
         gettext("Show every workflow again")}
    ]
    |> Enum.filter(& &1)
  end

  defp views(counts, context) do
    for {name, label, count} <- [
          {"new", gettext("New"), counts && counts.new},
          {"known", gettext("Known"), counts && counts.known},
          {"fixed", gettext("Fixed"), counts && counts.fixed},
          {"all", gettext("All"), counts && counts.all}
        ],
        do: %{
          value: name,
          label: label,
          count: count,
          patch: Section.path(context, %{"findings" => name})
        }
  end

  defp may_mark?(%Finding{} = finding, actor), do: Scope.may?(finding, :block_again, actor)
  defp may_mark?(_none, _actor), do: false

  attr(:counts, :map, required: true)

  defp gate(%{counts: %{keep: 0}} = assigns) do
    ~H"""
    <div
      class="mt-3 flex items-center gap-2.5 rounded-xl border border-[#cfe9dc] bg-[#f3f8f4] px-3 py-2.5 text-[12.5px] font-bold text-[#177a53]"
      data-testid="checks-findings-gate"
      data-state="open"
    >
      <Components.glyph name="check" size={15} />
      <span>{gettext("No new finding keeps a run from going on.")}</span>
    </div>
    """
  end

  defp gate(assigns) do
    ~H"""
    <div
      class="mt-3 flex items-center gap-2.5 rounded-xl border border-[#f0d5dc] bg-[#fbeef1] px-3 py-2.5 text-[12.5px] font-bold text-[#a23a52]"
      data-testid="checks-findings-gate"
      data-state="closed"
    >
      <Components.glyph name="shield" size={15} />
      <span class="flex-auto">{keeps(@counts)} {rest(@counts.known)}</span>
    </div>
    """
  end

  defp keeps(%{keep: 1}), do: gettext("1 new finding keeps 1 run from going on.")

  defp keeps(%{keep: keep, runs: runs}),
    do:
      gettext(
        ".input {$runs :number}\n.match $runs\none {{{$keep} new findings keep 1 run from going on.}}\n* {{{$keep} new findings keep {$runs} runs from going on.}}",
        keep: keep,
        runs: runs
      )

  defp rest(0), do: nil

  defp rest(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{The known one blocks nothing.}}\n* {{The {$count} known ones block nothing.}}",
        count: count
      )
end
