# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Findings do
  @moduledoc """
  "Findings" on Checks and learning (#337, design board Checks): what the checks found on live runs and
  still stands (`MishkaAutomation.Finding`, its `:check_findings` table), under a line that says how many
  new ones keep how many runs from going on. A finding opens a drawer, where a person marks it as known
  with a reason, makes a known one block again, or asks a second person about one of a security check.

  A section of the page (`MishkaAutomationWeb.Checks.Section`). It reads four parameters of the address:
  `findings` (`new`, `known` or `all`; `new` for any other word), `check` (a check's name) and
  `workflow` (its id), whose chips take them away, and `finding` (its id), the one whose drawer is
  open: a press puts it there, and the address opens it again. A master on All sites sees every
  site's, each with its site.

  The counts are of what the list is kept to (`check`, `workflow`). They are read off the paint, one
  query, again when a finding moves or the list is kept to something else; the rows follow by
  themselves.

  ## Test ids

  `checks-findings`, `checks-findings-view-<new|known|all>`, `checks-findings-gate` (`data-state`),
  `checks-findings-check`, `checks-findings-workflow`, `checks-findings-closed`; the drawer's `checks-finding-drawer`,
  `checks-finding-know`, `checks-finding-ask`, `checks-finding-block`, `checks-finding-run`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Evals.Findings, as: FindingRows
  alias MishkaAutomation.{Finding, People, Scope, Topics, Workflow}
  alias MishkaAutomationWeb.Checks.{FindingDrawer, FormWindow, Section}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaGervaz.Table.Web.Live, as: Table
  alias MishkaGervaz.Toast

  @drawer "checks-findings-drawer"
  @views ~w(new known all)
  @reads ["admin:dashboard:automation:workflow"]

  @doc "What it hears beside the page's own topics: a finding that moved."
  @spec topics(String.t()) :: [String.t()]
  def topics(site_id), do: Topics.findings(site_id)

  @doc "Where the rows of its table send their presses: this section, not the page."
  @spec target() :: String.t()
  def target, do: "#checks-findings-section"

  @impl true
  def mount(socket),
    do:
      {:ok,
       assign(socket,
         counts: nil,
         failed?: false,
         refresh_due: nil,
         open: nil,
         finding: nil,
         address: nil,
         workflow: nil,
         workflow_name: nil
       )}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(%{context: %{params: params} = context} = assigns, socket) do
    before = kept(socket)

    new_socket =
      socket
      |> assign(id: assigns.id, context: context)
      |> assign(view: view(params["findings"]), check: check(params["check"]))
      |> assign(may?: AccessPermissions.match?(context.actor, %{}, permissions: @reads))
      |> of_workflow(Helpers.uuid(params["workflow"]))
      |> counted_anew(before)
      |> first()
      |> opened(Helpers.uuid(params["finding"]))

    {:ok, new_socket}
  end

  defp view(name), do: Enum.find(@views, "new", &(&1 == name))

  defp check(name) when is_binary(name) and name != "", do: String.slice(name, 0, 160)
  defp check(_none), do: nil

  # The name of the workflow it is kept to, as the person may read it.
  defp of_workflow(%{assigns: %{workflow: id}} = socket, id), do: socket

  defp of_workflow(socket, nil), do: assign(socket, workflow: nil, workflow_name: nil)

  defp of_workflow(%{assigns: %{context: %{actor: actor, site_id: site_id}}} = socket, id) do
    socket
    |> assign(workflow: id, workflow_name: nil)
    |> MishkaGervaz.Messages.start_async(:workflow, fn -> {id, name(id, actor, site_id)} end)
  end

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
  defp kept(%{assigns: assigns}), do: %{check: assigns[:check], workflow_id: assigns.workflow}

  # The list is kept to something else than `before`: counted again. The first count is `first/1`'s.
  defp counted_anew(%{assigns: %{started?: true}} = socket, before) do
    case kept(socket) do
      ^before -> socket
      _other -> refresh(socket, now: true)
    end
  end

  defp counted_anew(socket, _before), do: socket

  # How many are new and known, and how many runs the new ones keep, as the person may read them.
  defp read(%{assigns: %{context: %{actor: actor, site_id: site_id}}} = socket) do
    kept = kept(socket)
    fn -> FindingRows.counts(actor, site_id, kept) end
  end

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
    |> Ash.Query.for_read(Scope.action(actor, :rows), %{}, Scope.opts(actor, site_id))
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.load(asked_by: [:name, :email])
    |> Ash.read_one!()
    |> named(actor)
  end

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
    do: {:noreply, Section.go(socket, %{"findings" => view, "check" => nil})}

  def handle_event("know", _params, %{assigns: %{finding: %{} = finding}} = socket),
    do:
      {:noreply, Section.ask(socket, FindingDrawer.know(), "finding_know", %{"id" => finding.id})}

  def handle_event("ask", _params, %{assigns: %{finding: %{} = finding}} = socket),
    do: {:noreply, Section.ask(socket, FindingDrawer.ask(), "finding_ask", %{"id" => finding.id})}

  def handle_event("block", _params, %{assigns: %{finding: %{} = finding}} = socket),
    do: {:noreply, changed(socket, finding.id, :block_again, %{})}

  def handle_event("retry", _params, socket),
    do: {:noreply, socket |> assign(failed?: false) |> refresh(now: true)}

  def handle_event(_press, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:refresh, {:ok, counts}, socket),
    do: {:noreply, socket |> assign(counts: counts, failed?: false) |> Refresh.refreshed(&read/1)}

  def handle_async(:refresh, {:exit, _reason}, socket),
    do: {:noreply, socket |> assign(failed?: true) |> Refresh.refreshed(&read/1)}

  def handle_async(:finding, {:ok, {id, finding}}, %{assigns: %{open: id}} = socket),
    do: {:noreply, assign(socket, :finding, finding || :gone)}

  def handle_async(:finding, {:ok, _of_another}, socket), do: {:noreply, socket}

  def handle_async(:finding, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, :finding, :gone)}

  def handle_async(:workflow, {:ok, {id, name}}, %{assigns: %{workflow: id}} = socket),
    do: {:noreply, assign(socket, :workflow_name, name)}

  def handle_async(:workflow, _of_another, socket), do: {:noreply, socket}

  ## What it shows

  @impl true
  def render(assigns) do
    ~H"""
    <div id="checks-findings-section">
      <Section.card id="findings" data-testid="checks-findings">
        <Section.head title={gettext("Findings")}>
          <:sub>
            {gettext("Every check reports in one shape, whatever made it. Press one to see it.")}
          </:sub>
          <div :if={@may?} class="flex max-w-full flex-wrap items-center gap-2">
            <.link
              :if={@check}
              patch={Section.path(@context, %{"check" => nil})}
              title={gettext("Show every check again")}
              class="inline-flex max-w-[220px] items-center gap-1.5 rounded-lg border border-[#c3c1f0] bg-[#f2f1fc] px-2 py-1 text-[11.5px] font-bold text-[#4f4bcc] no-underline"
              data-testid="checks-findings-check"
            >
              <span class="truncate">{gettext("Only: {$check}", check: @check)}</span>
              <Components.glyph name="x" size={10} stroke="2.4" />
            </.link>
            <.link
              :if={@workflow}
              patch={Section.path(@context, %{"workflow" => nil})}
              title={gettext("Show every workflow again")}
              class="inline-flex max-w-[220px] items-center gap-1.5 rounded-lg border border-[#c3c1f0] bg-[#f2f1fc] px-2 py-1 text-[11.5px] font-bold text-[#4f4bcc] no-underline"
              data-testid="checks-findings-workflow"
            >
              <span class="truncate">
                {gettext("Only: {$check}", check: @workflow_name || gettext("one workflow"))}
              </span>
              <Components.glyph name="x" size={10} stroke="2.4" />
            </.link>
            <Components.segmented
              label={gettext("Which findings")}
              value={@view}
              options={views(@counts, @context)}
              testid="checks-findings-view"
            />
          </div>
        </Section.head>
        <p
          :if={!@may?}
          class="m-0 mt-3 text-[13px] font-medium text-[#5c5a54]"
          data-testid="checks-findings-closed"
        >
          {gettext(
            "What checks find is part of a workflow's runs, and you may not open workflows here."
          )}
        </p>
        <Section.failed
          :if={@may? and @failed? and is_nil(@counts)}
          title={gettext("The findings could not be counted")}
          target={@myself}
          testid="checks-findings-error"
        />
        <.gate :if={@may? and @counts != nil} counts={@counts} />
        <div :if={@may?} class="mt-3">
          <.live_component
            module={Table}
            id="check-findings"
            resource={Finding}
            current_user={@context.actor}
            url_state={filters(@view, @check, @workflow)}
          />
        </div>
      </Section.card>
      <FindingDrawer.drawer
        id="checks-findings-drawer"
        finding={@finding}
        may?={may_mark?(@finding, @context.actor)}
        myself={@myself}
      />
    </div>
    """
  end

  defp filters(view, check, workflow),
    do: %{filters: %{seen: if(view != "all", do: view), check: check, workflow: workflow}}

  defp views(counts, context) do
    for {name, label, count} <- [
          {"new", gettext("New"), counts && counts.new},
          {"known", gettext("Known"), counts && counts.known},
          {"all", gettext("All"), nil}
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
