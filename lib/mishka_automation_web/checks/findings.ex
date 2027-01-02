# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Findings do
  @moduledoc """
  "Findings" on Checks and learning (#337, design board Checks): what the checks found on live runs
  (`MishkaAutomation.Finding`, its `:check_findings` table), what is new, known, fixed or ended, or all of it. A
  finding opens a drawer, where a person marks it as known with a reason, makes a known one block again,
  or asks a second person about one of a security check.

  The section of the tab Findings (`MishkaAutomationWeb.Checks.Section`). It reads these parameters of
  the address:

    * `findings`: `new`, `known`, `fixed`, `ended` or `all`; `new` for any other word. The first four
      make up all of them;
    * `check` (its entry, `MishkaAutomation.Evals.Packs.entry/2`, which stays when it gets another name),
      `pack` (its key), `workflow` and `run` (their ids): what the list is kept
      to, each a chip whose × takes it away and leaves the view as it is. A view keeps the chips. "+ Check",
      "+ Workflow" and "+ Pack" pick one of those something was found of, read when it is pressed;
    * `q`: the words it is searched by (`MishkaAutomationWeb.Checks.Find`);
    * `finding` (its id): the one whose drawer is open. A press puts it there, and the address opens it
      again, whatever became of it.

  On New with no chip a line says how many new ones keep how many runs from going on. A master who shows
  every site sees every site's, each with its site; one that is opened by its address opens for a master
  whatever site is picked, and what is done to it is done on its own site.

  The counts are of what the list is kept to. They are read off the paint, one query, again when a
  finding moves or the list is kept to something else; the rows follow by themselves. One query more asks
  whether any step was checked, when there is no finding at all.

  ## Test ids

  `checks-findings`, `checks-findings-view-<new|known|fixed|ended|all>`, `checks-findings-gate` (`data-state`),
  `checks-findings-check`, `checks-findings-pack`, `checks-findings-workflow`, `checks-findings-run`,
  `checks-findings-closed`, `checks-findings-unchecked`; the search box's and the pickers' in
  `MishkaAutomationWeb.Checks.Find`, the drawer's in `MishkaAutomationWeb.Checks.FindingDrawer`, the rows' in
  `MishkaAutomationWeb.Templates.CheckFindings`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Evals.Candidates
  alias MishkaAutomation.Evals.{EverySite, Packs}
  alias MishkaAutomation.Evals.Findings, as: FindingRows
  alias MishkaAutomation.{Finding, People, Run, Scope, StepCheck, Topics, Workflow}

  alias MishkaAutomationWeb.Checks.{
    Find,
    FindingDrawer,
    FormWindow,
    LessonOfFinding,
    Section,
    Words
  }

  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaGervaz.Table.Web.Live, as: Table
  alias MishkaGervaz.Toast

  @drawer "checks-findings-drawer"
  @views ~w(new known fixed ended all)
  @chips ~w(check pack workflow run)
  @kept [:check, :pack, :workflow, :run]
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
         check: nil,
         pack: nil,
         workflow: nil,
         run: nil,
         names: %{},
         pick: nil,
         choices: nil
       )}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(%{context: %{params: params} = context} = assigns, socket) do
    before = kept(socket)

    new_socket =
      socket
      |> assign(id: assigns.id, context: context)
      |> assign(view: view(params["findings"]))
      |> assign(may?: reads?(context.actor))
      |> Find.follow(params["q"])
      |> kept_to(%{
        check: word(params["check"], 260),
        pack: word(params["pack"], 120),
        workflow: Helpers.uuid(params["workflow"]),
        run: Helpers.uuid(params["run"])
      })
      |> counted_anew(before)
      |> first()
      |> opened(Helpers.uuid(params["finding"]))

    {:ok, new_socket}
  end

  defp view(name), do: Enum.find(@views, "new", &(&1 == name))

  defp word(given, most) when is_binary(given) and given != "", do: String.slice(given, 0, most)
  defp word(_none, _most), do: nil

  # What it is kept to, and the names of it, as the person may read them.
  defp kept_to(%{assigns: %{context: context} = assigns} = socket, kept) do
    cond do
      Map.take(assigns, @kept) == kept ->
        socket

      Enum.all?(kept, fn {_of, id} -> is_nil(id) end) ->
        socket |> assign(kept) |> assign(names: %{})

      true ->
        socket |> assign(kept) |> assign(names: %{}) |> named_anew(kept, context)
    end
  end

  defp named_anew(socket, kept, %{actor: actor, site_id: site_id}) do
    MishkaGervaz.Messages.start_async(socket, :names, fn ->
      {kept,
       for({of, id} when id != nil <- kept, into: %{}, do: {of, name(of, id, actor, site_id)})}
    end)
  end

  # As its pack calls it now; a check of a step's own, or one that left its pack, as it was called when
  # it found something last.
  defp name(:check, entry, actor, site_id) do
    with nil <- check_name(Packs.of_entry(entry), site_id),
         %{rows: [%{check_name: name}]} <-
           FindingRows.newest(actor, site_id, %{check: entry}, 1) do
      name
    else
      %{rows: []} -> nil
      name -> name
    end
  end

  defp name(:pack, key, _actor, site_id), do: pack_name(key, site_id)

  defp name(:workflow, id, actor, site_id) do
    workflow = one_of(Workflow, :name, id, actor, site_id)
    workflow && workflow.name
  end

  defp name(:run, id, actor, site_id) do
    run = one_of(Run, :number, id, actor, site_id)
    run && run.number
  end

  defp check_name(nil, _site_id), do: nil

  defp check_name({pack, id}, site_id) do
    with %{checks: checks} <- packs([pack], site_id)[pack],
         %{name: name} <- Enum.find(checks, &(&1.id == id)),
         do: name
  end

  defp pack_name(key, site_id), do: named_pack(packs([key], site_id), key)

  defp packs(keys, nil), do: EverySite.fetch(keys)
  defp packs(keys, site_id), do: Packs.fetch(keys, site_id)

  defp named_pack(packs, key), do: packs[key] && packs[key].name

  defp one_of(resource, field, id, actor, site_id) do
    action = if Scope.master?(actor), do: :read_any, else: :read

    resource
    |> Ash.Query.for_read(action, %{}, Scope.opts(actor, site_id))
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id, field])
    |> Ash.read_one!()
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
    do: %{
      check: assigns[:check],
      pack: assigns.pack,
      workflow_id: assigns.workflow,
      run_id: assigns.run,
      q: assigns[:q]
    }

  defp narrowed?(%{check: nil, pack: nil, workflow: nil, run: nil, q: nil}), do: false
  defp narrowed?(_kept), do: true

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
    any? = narrowed?(socket.assigns)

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
    case Section.moved?(topics, &topics/1, site_id) do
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

  defp heard(socket, {:checks_find, text}), do: Find.typed(socket, text)

  defp heard(socket, {:answer, "finding_know", %{"id" => id, "reason" => why}}),
    do: changed(socket, id, :know, %{why: why})

  defp heard(socket, {:answer, "finding_ask", %{"id" => id, "reason" => why}}),
    do: changed(socket, id, :ask_known, %{why: why})

  defp heard(socket, {:answer, "finding_lesson", %{"id" => id, "reason" => text}}),
    do: changed(socket, id, :write_lesson, %{text: text})

  defp heard(socket, {:toast_undo, {:finding, action, id, params}}),
    do: changed(socket, id, action, params)

  defp heard(socket, _message), do: socket

  defp refresh(socket, opts \\ []), do: Refresh.refresh(socket, &read/1, opts)

  # The finding that is open is read again with the counts.
  defp again(%{assigns: %{open: nil}} = socket), do: socket
  defp again(%{assigns: %{open: id}} = socket), do: finding(socket, id)

  defp finding(%{assigns: %{context: %{actor: actor}}} = socket, id),
    do: MishkaGervaz.Messages.start_async(socket, :finding, fn -> {id, one(id, actor)} end)

  # Of any site for a master, whatever site is picked.
  defp one(id, actor) do
    actor = Scope.everywhere(actor)
    opts = Scope.opts(actor, actor.site_id)

    Finding
    |> Ash.Query.for_read(Scope.action(actor, :rows), %{seen: :any}, opts)
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.load(asked_by: [:name, :email])
    |> Ash.read_one!()
    |> named(actor)
    |> exampled(actor)
  end

  # Who the person is on the finding's own site.
  defp there(%{site_id: site_id}, actor), do: Scope.at(actor, site_id)

  defp exampled(nil, _actor), do: nil

  defp exampled(finding, actor),
    do:
      Ash.Resource.put_metadata(
        finding,
        :example,
        Candidates.about(finding, there(finding, actor))
      )

  # Who called it known and who asked, as the reader may name them.
  defp named(nil, _actor), do: nil

  defp named(finding, actor) do
    [known_by] = People.names([finding], :known_by, actor)
    [asked_by] = People.names([finding], :asked_by, actor)
    Ash.Resource.put_metadata(finding, :names, %{known_by: known_by, asked_by: asked_by})
  end

  defp changed(%{assigns: %{context: %{actor: actor}}} = socket, id, action, params) do
    with %Finding{} = finding <- held(socket, id),
         {:ok, done} <- Scope.update(finding, action, params, there(finding, actor)) do
      said(action, finding, done)
    else
      nil -> Toast.send_toast(:error, gettext("This finding is not there any more."))
      {:error, error} -> Toast.send_toast(:error, FormWindow.sentence(error))
    end

    socket |> refresh(now: true) |> again()
  end

  # The one the drawer shows, or, for an Undo after it closed, read again.
  defp held(%{assigns: %{finding: %{id: id} = finding}}, id), do: finding

  defp held(%{assigns: %{context: %{actor: actor}}}, id), do: one(id, actor)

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

  defp said(:write_lesson, _finding, _done),
    do: Toast.send_toast(:ok, gettext("The lesson is written and waits for a yes under Lessons."))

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
    do: {:noreply, Section.go(socket, Map.from_keys(["q" | @chips], nil))}

  # The same button again puts its picker away.
  def handle_event("pick", %{"key" => key}, %{assigns: %{pick: key}} = socket),
    do: {:noreply, assign(socket, pick: nil, choices: nil)}

  def handle_event("pick", %{"key" => key}, %{assigns: %{context: context, may?: true}} = socket)
      when key in ["check", "pack", "workflow"] do
    %{actor: actor, site_id: site_id} = context

    new_socket =
      socket
      |> assign(pick: key, choices: nil)
      |> MishkaGervaz.Messages.start_async(:choices, fn -> {key, choices(key, actor, site_id)} end)

    {:noreply, new_socket}
  end

  def handle_event("know", _params, %{assigns: %{finding: %{} = finding}} = socket),
    do:
      {:noreply, Section.ask(socket, FindingDrawer.know(), "finding_know", %{"id" => finding.id})}

  def handle_event("ask", _params, %{assigns: %{finding: %{} = finding}} = socket),
    do: {:noreply, Section.ask(socket, FindingDrawer.ask(), "finding_ask", %{"id" => finding.id})}

  def handle_event("lesson", _params, %{assigns: %{finding: %{} = finding}} = socket) do
    {:noreply,
     Section.ask(socket, LessonOfFinding.ask(), "finding_lesson", %{"id" => finding.id})}
  end

  def handle_event("example", _params, %{assigns: %{finding: %{} = finding}} = socket) do
    case Candidates.of_finding(finding, there(finding, socket.assigns.context.actor)) do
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

  def handle_async(:names, {:ok, {kept, names}}, %{assigns: assigns} = socket) do
    case Map.take(assigns, @kept) do
      ^kept -> {:noreply, assign(socket, :names, names)}
      _of_another -> {:noreply, socket}
    end
  end

  def handle_async(:names, _unread, socket), do: {:noreply, socket}

  def handle_async(:choices, {:ok, {key, choices}}, %{assigns: %{pick: key}} = socket),
    do: {:noreply, assign(socket, :choices, choices)}

  def handle_async(:choices, {:ok, _of_another}, socket), do: {:noreply, socket}

  def handle_async(:choices, {:exit, _reason}, socket) do
    Toast.send_toast(:error, gettext("They could not be read. Press it again."))
    {:noreply, assign(socket, pick: nil, choices: nil)}
  end

  # Two of one name say their packs.
  defp choices("check", actor, site_id) do
    choices = FindingRows.choices(:check, actor, site_id)
    twice = choices -- Enum.uniq_by(choices, &elem(&1, 0))
    twice = MapSet.new(twice, &elem(&1, 0))

    of =
      for {name, entry} <- choices, name in twice, {pack, _id} = Packs.of_entry(entry), do: pack

    packs = if of == [], do: %{}, else: packs(of, site_id)

    choices
    |> Enum.map(fn {name, entry} ->
      {if(name in twice, do: in_pack(name, Packs.of_entry(entry), packs), else: name), entry}
    end)
    |> Enum.sort()
  end

  defp choices("workflow", actor, site_id),
    do: :workflow |> FindingRows.choices(actor, site_id) |> Enum.sort()

  defp choices("pack", actor, site_id) do
    keys = for {key, key} <- FindingRows.choices(:pack, actor, site_id), do: key
    packs = packs(keys, site_id)
    keys |> Enum.map(&{named_pack(packs, &1) || &1, &1}) |> Enum.sort()
  end

  defp in_pack(name, nil, _packs), do: gettext("{$check} · on a step", check: name)

  defp in_pack(name, {pack, _id}, packs),
    do: gettext("{$check} · {$pack}", check: name, pack: named_pack(packs, pack) || pack)

  ## What it shows

  @impl true
  def render(assigns) do
    chips = chips(assigns, assigns.names)
    assigns = assign(assigns, chips: chips, offers: offers(chips), nothing: nothing(assigns))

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
        <div
          :if={@may? and @checked? != false}
          class="mt-3 flex max-w-full flex-wrap items-center gap-2"
        >
          <Find.box of={:findings} q={@q} round={@find_round} user={@context.actor} />
          <Section.only
            :for={{key, text, title} <- @chips}
            to={Section.path(@context, %{key => nil})}
            title={title}
            testid={"checks-findings-" <> key}
          >
            {text}
          </Section.only>
          <Find.picks
            offers={@offers}
            pick={@pick}
            choices={@choices}
            user={@context.actor}
            target={@myself}
          />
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
          :if={
            @may? and @counts != nil and @checked? and @view == "new" and @chips == [] and is_nil(@q)
          }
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
        <Components.list_state
          :if={@nothing}
          status={:empty}
          title={@nothing.title}
          text={@nothing.text}
          testid="checks-findings-none"
        >
          <:action>
            <Components.action_button
              phx-click="every"
              phx-target={@myself}
              data-testid="checks-findings-every"
            >
              {gettext("Show every finding")}
            </Components.action_button>
          </:action>
        </Components.list_state>
        <div :if={@may? and @checked? != false and is_nil(@nothing)} class="mt-3">
          <.live_component
            module={Table}
            id={Section.of(@context, "check-findings")}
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

  # What it is kept to has no finding in any view, so no view is offered for it.
  defp nothing(%{counts: %{all: 0}, checked?: true, q: nil} = assigns) do
    if narrowed?(assigns), do: assigns |> gone?() |> Words.nothing()
  end

  defp nothing(_some), do: nil

  # A name that was asked for and is not there. Nothing is said before the names are read.
  defp gone?(%{names: names} = assigns),
    do: Enum.any?(@kept, &(assigns[&1] != nil and is_map_key(names, &1) and is_nil(names[&1])))

  # All, in the table's own word: over ones too.
  defp filters(view, %{workflow_id: workflow, run_id: run} = kept),
    do: %{
      filters: %{
        seen: if(view == "all", do: "any", else: view),
        check: kept.check,
        pack: kept.pack,
        workflow: workflow,
        run: run,
        q: kept.q
      }
    }

  # What the list is not kept to yet; a run is where a link leads.
  defp offers(chips) do
    for {key, words} <- [
          {"check", gettext("Check")},
          {"workflow", gettext("Workflow")},
          {"pack", gettext("Pack")}
        ],
        not List.keymember?(chips, key, 0),
        do: {key, words}
  end

  defp chips(%{check: check, pack: pack, workflow: workflow, run: run}, names) do
    [
      check &&
        {"check", gettext("Check: {$check}", check: names[:check] || gettext("one check")),
         gettext("Show every check again")},
      pack &&
        {"pack", gettext("Pack: {$pack}", pack: names[:pack] || gettext("one pack")),
         gettext("Show every pack again")},
      workflow &&
        {"workflow",
         gettext("Workflow: {$workflow}", workflow: names[:workflow] || gettext("one workflow")),
         gettext("Show every workflow again")},
      run && {"run", run_words(names[:run]), gettext("Show every run again")}
    ]
    |> Enum.filter(& &1)
  end

  defp run_words(nil), do: gettext("One run")
  defp run_words(number), do: gettext("Run {$run}", run: "##{number}")

  defp views(counts, context) do
    for {name, label, count} <- [
          {"new", gettext("New"), counts && counts.new},
          {"known", gettext("Known"), counts && counts.known},
          {"fixed", gettext("Fixed"), counts && counts.fixed},
          {"ended", gettext("Ended"), counts && counts.ended},
          {"all", gettext("All"), counts && counts.all}
        ],
        do: %{
          value: name,
          label: label,
          count: count,
          patch: Section.path(context, %{"findings" => name})
        }
  end

  defp may_mark?(%Finding{} = finding, actor),
    do: Scope.may?(finding, :block_again, there(finding, actor))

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
