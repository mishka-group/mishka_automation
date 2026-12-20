# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Evals.Suite do
  @moduledoc """
  One eval suite (#69, #242, design board Suite) at `/admin/dashboard/automation/evals/:id?tab=`:
  its name and what it proves, its pill (the share of cases its newest run passed, or that it is
  running or has not run yet), how many cases, what a failure stops, a banner of the run that
  runs now or of the newest one, and the tabs Cases, Runs and Settings.

  Only `knowledge` is here now (`MishkaAutomation.Knowledge.Eval`); another id reads as "This
  suite is not here" until Stage 9 (#25) adds the others and the Evals list (#43). The suite is
  made the first time a site opens it.

  Its tabs are parts of `automation.eval_suite` (`MishkaAutomation.Events.eval_suite_page/0`) on
  `"dashboard:page_parts"`: its own from `MishkaAutomation.Hooks.EvalSuitePage`, and Stage 9 or an
  extension adds its own the same way.

    * Add a case opens "Add a case" (`MishkaAutomation.Knowledge.Page.EvalCaseForm`); a case's
      drawer has Edit (a case written by hand), Hold it back or Use it for training again, and
      Remove (asks first).
    * Run it now asks a run as the person, who becomes its reader when it reads as nobody yet.
    * A run's drawer shows its numbers, against words alone in a hybrid run and without the
      reranker when the site picked one (#243), by memory, and its
      cases that do not pass.

  Writes are for a person who manages Knowledge's memories; whoever reads Knowledge reads the
  suite. A site admin opens their site's suite, a master the site picked in the head.

  Live: it follows the site's suite, cases and runs (`MishkaAutomation.Topics.eval/1`); a run that
  starts shows its banner, and one that finishes its result.

  ## Test ids

  `automation-eval-suite-page`, `eval-suite-not-here`, `eval-suite-pick-site`, `eval-suite-pill`,
  `eval-suite-cases-count`, `eval-suite-stops`, `eval-suite-add`, `eval-suite-run`,
  `eval-suite-banner-<kind>`, `eval-case-window`, `eval-case-save`, `eval-case-drawer`,
  `eval-case-edit`, `eval-case-hold`, `eval-case-remove`, `eval-run-drawer`; the tabs' own in
  `MishkaAutomationWeb.Evals.SuiteTabs` and the tables' templates.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.eval_suite")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  require Ash.Query

  alias MishkaAutomation.{EvalCase, EvalResult, EvalRun, Topics}
  alias MishkaAutomation.Knowledge.Eval
  alias MishkaAutomation.Knowledge.Page.{EvalCaseForm, EvalSettingsForm}
  alias MishkaAutomationWeb.{Components, Design, Routes, UIAdapter}
  alias MishkaAutomationWeb.Evals.Words
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, LivePage, PageParts, RecordPage, UrlNames, Windows}
  alias MishkaGervaz.Toast

  @page MishkaAutomation.Events.eval_suite_page()
  @parts ["knowledge"]
  @params ~w(tab show q)
  @cases [prefix: "ec", filters: [:show, :q]]
  @case_window "eval-case-window"
  @case_drawer "eval-case-drawer"
  @run_drawer "eval-run-drawer"
  @managers [
    "admin:dashboard:automation:knowledge:memory",
    "admin:api:automation:knowledge:memory"
  ]

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    user = AccessPermissions.with_permissions(socket.assigns.current_user)

    new_socket =
      socket
      |> assign(page_title: gettext("Eval suite"), part: id, reader: user, filters: %{})
      |> assign(may_manage?: AccessPermissions.match?(user, %{}, permissions: @managers))
      |> assign(window: nil, form_round: 0, opened: nil, drawer: nil, cases_state: nil)
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Toast.attach()
      |> load()
      |> MishkaAutomationWeb.Live.tables(&Topics.eval/1, &load/1, halt: false)

    {:ok, new_socket}
  end

  defp load(%{assigns: %{part: part}} = socket) when part not in @parts,
    do: assign(socket, suite: nil, missing: :not_here, tabs: [], context: %{})

  defp load(%{assigns: %{reader: %{site_id: nil}}} = socket),
    do: assign(socket, suite: nil, missing: :pick_site, tabs: [], context: %{})

  defp load(%{assigns: %{reader: user}} = socket) do
    case Eval.read_suite(user, user.site_id) || made(user) do
      nil ->
        assign(socket, suite: nil, missing: :not_here, tabs: [], context: %{})

      suite ->
        context = %{actor: user, site_id: suite.site_id, record: suite}

        socket
        |> assign(suite: suite, missing: nil, page_title: suite.name, context: context)
        |> assign(tabs: PageParts.all(@page, :tab, context))
    end
  end

  # The suite is made the first time a site opens it, then read as the person.
  defp made(user) do
    with {:ok, _suite} <- Eval.suite(user.site_id), do: Eval.read_suite(user, user.site_id)
  end

  @impl true
  def handle_params(params, uri, socket) do
    filters =
      params |> Map.take(@params) |> Map.reject(fn {_key, value} -> value in [nil, ""] end)

    new_socket =
      socket
      |> assign(filters: filters)
      |> assign(cases_state: UrlNames.decode(Map.drop(filters, ["tab"]), uri, EvalCase, @cases))
      |> assign(tab: RecordPage.tab(socket.assigns.tabs, params))

    {:noreply, new_socket}
  end

  ## Presses

  @impl true
  def handle_event("eval_cases_search", %{"q" => q}, socket),
    do: {:noreply, patch(socket, %{"q" => q |> String.trim() |> String.slice(0, 120)})}

  def handle_event("eval_run_now", _params, %{assigns: %{suite: %{} = suite}} = socket) do
    new_socket =
      case MishkaAutomation.ask_eval_run(suite, opts(socket)) do
        {:ok, _suite} ->
          socket |> load() |> Toast.push(:ok, gettext("It runs now. Its result shows here."))

        {:error, _error} ->
          Toast.push(socket, :error, gettext("It could not start. Try again."))
      end

    {:noreply, new_socket}
  end

  def handle_event("eval_add", _params, %{assigns: %{suite: %{}}} = socket) do
    new_socket =
      socket
      |> assign(window: :case, opened: nil)
      |> update(:form_round, &(&1 + 1))
      |> Windows.open(@case_window)

    {:noreply, new_socket}
  end

  def handle_event("eval_case", %{"id" => id}, socket) do
    new_socket =
      case read_case(socket, id) do
        nil -> socket
        kase -> socket |> assign(drawer: {:case, kase}) |> Windows.open(@case_drawer, :drawer)
      end

    {:noreply, new_socket}
  end

  def handle_event("eval_run", %{"id" => id}, socket) do
    new_socket =
      case read_run(socket, id) do
        nil -> socket
        run -> socket |> assign(drawer: {:run, run}) |> Windows.open(@run_drawer, :drawer)
      end

    {:noreply, new_socket}
  end

  def handle_event("eval_case_edit", _params, %{assigns: %{drawer: {:case, kase}}} = socket) do
    new_socket =
      socket
      |> Windows.close(@case_drawer)
      |> assign(window: :case, opened: kase)
      |> update(:form_round, &(&1 + 1))
      |> Windows.open(@case_window)

    {:noreply, new_socket}
  end

  def handle_event("eval_case_hold", _params, %{assigns: %{drawer: {:case, kase}}} = socket) do
    new_socket =
      case MishkaAutomation.hold_eval_case(kase, %{held: !kase.held}, opts(socket)) do
        {:ok, held} ->
          socket
          |> assign(drawer: {:case, Map.put(kase, :held, held.held)})
          |> Toast.push(:ok, held_text(held))

        {:error, _error} ->
          Toast.push(socket, :error, gettext("It could not be changed. Try again."))
      end

    {:noreply, new_socket}
  end

  def handle_event("eval_case_remove", _params, %{assigns: %{drawer: {:case, kase}}} = socket) do
    confirm = [
      title: gettext("Remove this case?"),
      body: gettext("Its past results keep its name. A new run leaves it out."),
      tone: :danger,
      confirm_label: gettext("Remove it")
    ]

    {:noreply, Ask.ask(socket, confirm, kase, "eval_case_removed")}
  end

  def handle_event("eval_case_removed", _params, %{assigns: %{drawer: {:case, kase}}} = socket) do
    new_socket =
      case MishkaAutomation.remove_eval_case(kase, opts(socket)) do
        :ok ->
          socket
          |> Windows.close(@case_drawer)
          |> assign(drawer: nil)
          |> load()
          |> Toast.push(:ok, gettext("The case is removed."))

        {:error, _error} ->
          Toast.push(socket, :error, gettext("It could not be removed. Try again."))
      end

    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp patch(socket, changes) do
    query = socket.assigns.filters |> Map.merge(changes) |> UrlNames.query()
    path = Routes.eval_suite_path(socket.assigns.part)
    push_patch(socket, to: (query == "" && path) || path <> "?" <> query)
  end

  defp opts(%{assigns: %{reader: user, suite: suite}}), do: [actor: user, tenant: suite.site_id]

  defp read_case(%{assigns: %{suite: %{} = suite}} = socket, id) do
    with {:ok, _uuid} <- Ecto.UUID.cast(id),
         {:ok, kase} <-
           EvalCase
           |> Ash.Query.filter(id == ^id and suite_id == ^suite.id)
           |> Ash.Query.load([:memory, last_result: [:run]])
           |> Ash.read_one(opts(socket)) do
      kase
    else
      _none -> nil
    end
  end

  defp read_case(_socket, _id), do: nil

  # A run with its cases' results, the ones that do not pass first. Two reads.
  defp read_run(%{assigns: %{suite: %{} = suite}} = socket, id) do
    with {:ok, _uuid} <- Ecto.UUID.cast(id),
         {:ok, %EvalRun{} = run} <-
           EvalRun
           |> Ash.Query.filter(id == ^id and suite_id == ^suite.id)
           |> Ash.Query.load(results: EvalResult |> Ash.Query.sort(passed: :asc, name: :asc))
           |> Ash.read_one(opts(socket)) do
      run
    else
      _none -> nil
    end
  end

  defp read_run(_socket, _id), do: nil

  defp held_text(%{held: true}), do: gettext("Held back. It still runs and counts.")
  defp held_text(_case), do: gettext("It is used for training again.")

  ## What the page hears

  @impl true
  def handle_info({:form_saved, :create, %EvalCaseForm{kept: kept}}, socket) do
    new_socket =
      socket
      |> Windows.close(@case_window)
      |> assign(window: nil)
      |> load()
      |> Toast.push(:ok, gettext("Kept \"{$name}\". It runs with the next run.", name: kept.name))

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %EvalSettingsForm{}}, socket) do
    new_socket =
      socket
      |> update(:form_round, &(&1 + 1))
      |> load()
      |> Toast.push(:ok, gettext("The settings are saved."))

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, EvalCaseForm}, socket),
    do: {:noreply, socket |> Windows.close(@case_window) |> assign(window: nil)}

  def handle_info(
        %Phoenix.Socket.Broadcast{topic: "automation:eval_" <> _rest} = message,
        socket
      ),
      do: {:noreply, LivePage.heard_row(socket, message, %{}, &load/1)}

  def handle_info(_message, socket), do: {:noreply, socket}

  ## Drawing

  @impl true
  def render(%{suite: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-eval-suite-page">
      <Components.banner :if={@missing == :pick_site} tone={:info} testid="eval-suite-pick-site">
        {gettext("A suite is one site's. Pick its site in the head to open it.")}
      </Components.banner>
      <RecordPage.not_here
        :if={@missing == :not_here}
        title={gettext("This suite is not here")}
        text={gettext("It may belong to another part, or the address may be wrong.")}
        back={gettext("Back to Knowledge")}
        navigate={Routes.knowledge_path()}
        testid="eval-suite-not-here"
      />
    </div>
    """
  end

  def render(assigns) do
    suite = assigns.suite
    last = loaded(suite.last_run)

    assigns =
      assigns
      |> assign(:last, last)
      |> assign(:running, loaded(suite.current_run))
      |> assign(:pill, pill(suite, last))
      |> assign(
        :tab_links,
        RecordPage.tab_links(
          assigns.tabs,
          suite,
          Routes.eval_suite_path(assigns.part),
          Map.take(assigns.filters, ["tab"])
        )
      )
      |> assign(
        :part_context,
        Map.merge(assigns.context, %{
          filters: assigns.filters,
          cases_state: assigns.cases_state,
          may_manage?: assigns.may_manage?,
          form_round: assigns.form_round
        })
      )

    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-eval-suite-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <RecordPage.frame
        title={@suite.name}
        trail={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("Knowledge"), navigate: Routes.knowledge_path()},
          %{label: gettext("Eval suite")}
        ]}
        title_class={Components.serif_font()}
        testid="eval-suite"
      >
        <:pill>
          <Components.pill entry={@pill} testid="eval-suite-pill" />
          <Components.chip testid="eval-suite-cases-count">
            {gettext(".input {$count :number}\n.match $count\none {{1 case}}\n* {{{$count} cases}}",
              count: @suite.cases_count
            )}
          </Components.chip>
          <Components.chip testid="eval-suite-stops">
            {gettext("A failure stops: {$what}", what: Words.stops(@suite.stops))}
          </Components.chip>
        </:pill>
        <:sub>{@suite.proves}</:sub>
        <:actions :if={@may_manage?}>
          <Components.action_button
            class="h-10!"
            icon="plus"
            phx-click="eval_add"
            data-testid="eval-suite-add"
          >
            {gettext("Add a case")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            class="h-10!"
            icon="play"
            phx-click="eval_run_now"
            phx-disable-with={gettext("Starting…")}
            disabled={not is_nil(@running) or not is_nil(@suite.asked_at)}
            data-testid="eval-suite-run"
          >
            {gettext("Run it now")}
          </Components.action_button>
        </:actions>
        <.banner suite={@suite} last={@last} running={@running} />
        <RecordPage.tabs tabs={@tab_links} tab={@tab && @tab.key} />
        <PageParts.part
          :if={@tab}
          part={@tab}
          id={"eval-suite-tab-" <> @tab.key}
          record={@suite}
          context={@part_context}
        />
      </RecordPage.frame>

      <.case_window
        :if={@window == :case}
        round={@form_round}
        user={@reader}
        suite={@suite}
        kase={@opened}
      />

      <Windows.drawer
        id="eval-case-drawer"
        title={(match?({:case, _}, @drawer) && elem(@drawer, 1).name) || ""}
        sub={gettext("A case")}
        icon="hero-check-badge"
      >
        <.case_drawer :if={match?({:case, _}, @drawer)} kase={elem(@drawer, 1)} may?={@may_manage?} />
      </Windows.drawer>

      <Windows.drawer
        id="eval-run-drawer"
        title={(match?({:run, _}, @drawer) && Words.result(elem(@drawer, 1))) || ""}
        sub={(match?({:run, _}, @drawer) && Words.why(elem(@drawer, 1).why)) || ""}
        icon="hero-play"
      >
        <.run_drawer :if={match?({:run, _}, @drawer)} run={elem(@drawer, 1)} />
      </Windows.drawer>

      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp loaded(%Ash.NotLoaded{}), do: nil
  defp loaded(value), do: value

  defp pill(suite, last) do
    {tone, label} =
      cond do
        suite.current_run not in [nil, %Ash.NotLoaded{}] -> {:info, gettext("Running…")}
        is_nil(last) -> {:mute, gettext("Not run yet")}
        true -> {Words.tone(last), gettext("{$percent}% pass", percent: Words.percent(last) || 0)}
      end

    tone |> Design.tone() |> Map.merge(%{label: label, pulse: nil})
  end

  attr(:suite, :map, required: true)
  attr(:last, :map, default: nil)
  attr(:running, :map, default: nil)

  defp banner(%{running: %{}} = assigns) do
    ~H"""
    <Components.banner tone={:info} icon="play" testid="eval-suite-banner-running">
      {gettext("It is running as {$why}. Its result shows here when it finishes.",
        why: Words.why(@running.why)
      )}
    </Components.banner>
    """
  end

  defp banner(%{last: nil} = assigns) do
    ~H"""
    <Components.banner tone={:mute} icon="info" testid="eval-suite-banner-fresh">
      {gettext(
        "It has not run yet. Add a case, a question and the note that must come back, then run it."
      )}
    </Components.banner>
    """
  end

  defp banner(%{last: %{passed: true}} = assigns) do
    ~H"""
    <Components.banner tone={:ok} icon="check" testid="eval-suite-banner-passed">
      {gettext(
        "Its last run passed {$passing} of {$cases} cases, at its bar of {$bar}%. Recall at three {$recall}, MRR {$mrr}.",
        passing: @last.passing,
        cases: @last.cases,
        bar: @last.bar,
        recall: Words.share(@last.recall_3),
        mrr: Words.mrr(@last.mrr)
      )}
    </Components.banner>
    """
  end

  defp banner(assigns) do
    ~H"""
    <Components.banner tone={:warn} testid="eval-suite-banner-below">
      {gettext(
        "Its last run passed {$passing} of {$cases} cases, under its bar of {$bar}%. {$worse} got worse.",
        passing: @last.passing,
        cases: @last.cases,
        bar: @last.bar,
        worse: @last.worse
      )}
    </Components.banner>
    """
  end

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:suite, :map, required: true)
  attr(:kase, :map, default: nil)

  defp case_window(assigns) do
    kase = assigns.kase
    suite = assigns.suite

    defaults =
      case kase do
        nil ->
          %{suite_id: suite.id, site_id: suite.site_id, within: "3", held: false}

        kase ->
          %{
            suite_id: suite.id,
            site_id: suite.site_id,
            case_id: kase.id,
            name: kase.name,
            question: kase.input["question"],
            memory_id: kase.memory_id,
            note_ids: for(%{"note_id" => id} <- kase.expect, do: id),
            within: to_string(kase.within),
            held: kase.held
          }
      end

    assigns =
      assign(assigns,
        form_id: "eval-case-form-#{assigns.round}",
        resource: EvalCaseForm,
        defaults: defaults
      )

    ~H"""
    <UIAdapter.window
      id="eval-case-window"
      icon="plus"
      title={(@kase && gettext("Edit the case")) || gettext("Add a case")}
      sub={gettext("A question, and the note that must come back for it.")}
      request_close={Windows.ask_close("eval-case-window")}
      class="sm:w-[min(640px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        defaults={@defaults}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button phx-click={Windows.ask_close("eval-case-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          phx-disable-with={gettext("Saving…")}
          data-testid="eval-case-save"
        >
          {(@kase && gettext("Save the case")) || gettext("Add the case")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  attr(:kase, :map, required: true)
  attr(:may?, :boolean, required: true)

  defp case_drawer(assigns) do
    assigns =
      assigns
      |> assign(:result, loaded(assigns.kase.last_result))
      |> assign(:memory, loaded(assigns.kase.memory))

    ~H"""
    <div class="flex flex-col gap-3 text-[12.5px]" data-testid="eval-case-drawer-body">
      <section>
        <h3 class="m-0 text-[11px] font-bold text-[#6f6d68]">{gettext("Question")}</h3>
        <p class="m-0 mt-1 font-semibold text-[#17161a]">{@kase.input["question"]}</p>
      </section>
      <section>
        <h3 class="m-0 text-[11px] font-bold text-[#6f6d68]">{gettext("It passes when")}</h3>
        <p class="m-0 mt-1 font-semibold">{Words.rule(@kase)}</p>
        <p class="m-0 mt-1 text-[#6f6d68]">
          {gettext("Asked in {$memory} · {$origin}",
            memory: (@memory && @memory.name) || gettext("every memory it reads"),
            origin: Words.origin(@kase)
          )}
        </p>
      </section>
      <section>
        <h3 class="m-0 text-[11px] font-bold text-[#6f6d68]">{gettext("Last result")}</h3>
        <p class="m-0 mt-1 font-bold">{Words.case_result(@result)}</p>
        <p :if={@result} class="m-0 mt-1 text-[#3a382f]" data-testid="eval-case-expected">
          {Words.expected(@result)}
        </p>
        <section :if={above(@result) != []} data-testid="eval-case-above">
          <h4 class="m-0 mt-2 text-[11px] font-bold text-[#6f6d68]">
            {(@result.rank && gettext("Above it")) || gettext("What came instead")}
          </h4>
          <ol class="m-0 mt-1 ps-5 text-[#3a382f]">
            <li :for={title <- above(@result)}>{title}</li>
          </ol>
        </section>
      </section>
      <Components.drawer_note :if={@kase.origin == :plugin} tone={:info}>
        {gettext("A plugin ships this case. It can be held back, never changed or removed here.")}
      </Components.drawer_note>
      <div :if={@may?} class="flex flex-wrap gap-2">
        <Components.action_button
          :if={@kase.origin == :hand}
          icon="edit"
          phx-click="eval_case_edit"
          data-testid="eval-case-edit"
        >
          {gettext("Edit")}
        </Components.action_button>
        <Components.action_button phx-click="eval_case_hold" data-testid="eval-case-hold">
          {(@kase.held && gettext("Use it for training again")) || gettext("Hold it back")}
        </Components.action_button>
        <Components.action_button
          :if={@kase.origin == :hand}
          variant={:danger_outline}
          icon="trash"
          phx-click="eval_case_remove"
          data-testid="eval-case-remove"
        >
          {gettext("Remove")}
        </Components.action_button>
      </div>
    </div>
    """
  end

  # The hits that came before the case's note, or the first ones when it did not come back.
  defp above(%{rank: rank, top: top}) when is_integer(rank), do: Enum.take(top, rank - 1)
  defp above(%{top: top}), do: top
  defp above(_none), do: []

  attr(:run, :map, required: true)

  defp run_drawer(assigns) do
    results = loaded(assigns.run.results) || []

    assigns =
      assigns
      |> assign(:failing, Enum.reject(results, & &1.passed))
      |> assign(:words, assigns.run.words)
      |> assign(:unranked, assigns.run.unranked)

    ~H"""
    <div class="flex flex-col gap-3 text-[12.5px]" data-testid="eval-run-drawer-body">
      <Components.drawer_note :if={@run.state == :failed} tone={:danger}>
        {@run.failure}
      </Components.drawer_note>
      <dl class={[
        "m-0 grid gap-x-4 gap-y-1.5",
        (@unranked && "grid-cols-[1fr_auto_auto_auto]") || "grid-cols-[1fr_auto_auto]"
      ]}>
        <dt class="font-bold text-[#6f6d68]"></dt>
        <dd class="m-0 text-[11px] font-bold text-[#6f6d68]">{gettext("This run")}</dd>
        <dd class="m-0 text-[11px] font-bold text-[#6f6d68]">{@words && gettext("Words alone")}</dd>
        <dd
          :if={@unranked}
          class="m-0 text-[11px] font-bold text-[#6f6d68]"
          data-testid="eval-run-unranked"
        >
          {gettext("Without the reranker")}
        </dd>
        <dt class="font-medium text-[#6f6d68]">{gettext("Cases that pass")}</dt>
        <dd class="m-0 font-bold">{@run.passing} / {@run.cases}</dd>
        <dd class="m-0">{@words && "#{@words["passing"]} / #{@words["cases"]}"}</dd>
        <dd :if={@unranked} class="m-0">{"#{@unranked["passing"]} / #{@unranked["cases"]}"}</dd>
        <dt class="font-medium text-[#6f6d68]">{gettext("Recall at three")}</dt>
        <dd class="m-0 font-bold">{Words.share(@run.recall_3)}</dd>
        <dd class="m-0">{@words && Words.share(@words["recall_3"])}</dd>
        <dd :if={@unranked} class="m-0">{Words.share(@unranked["recall_3"])}</dd>
        <dt class="font-medium text-[#6f6d68]">{gettext("Recall at ten")}</dt>
        <dd class="m-0 font-bold">{Words.share(@run.recall_10)}</dd>
        <dd class="m-0">{@words && Words.share(@words["recall_10"])}</dd>
        <dd :if={@unranked} class="m-0">{Words.share(@unranked["recall_10"])}</dd>
        <dt class="font-medium text-[#6f6d68]">{gettext("MRR")}</dt>
        <dd class="m-0 font-bold">{Words.mrr(@run.mrr)}</dd>
        <dd class="m-0">{@words && Words.mrr(@words["mrr"])}</dd>
        <dd :if={@unranked} class="m-0">{Words.mrr(@unranked["mrr"])}</dd>
        <dt class="font-medium text-[#6f6d68]">{gettext("Got worse")}</dt>
        <dd class="m-0 font-bold">{@run.worse}</dd>
        <dd class="m-0"></dd>
        <dd :if={@unranked} class="m-0"></dd>
      </dl>
      <p :if={@run.reranker} class="m-0 text-[#6f6d68]" data-testid="eval-run-reranker">
        {gettext("Reranker: {$reranker}", reranker: @run.reranker)}
      </p>
      <p class="m-0 text-[#6f6d68]">
        {gettext("Model: {$model} · {$time}",
          model: @run.model || gettext("words alone"),
          time: Words.time(@run.ms)
        )}
      </p>
      <section :if={@failing != []}>
        <h3 class="m-0 text-[11px] font-bold text-[#6f6d68]">{gettext("Cases that do not pass")}</h3>
        <ul class="m-0 mt-1 flex list-none flex-col gap-1 p-0">
          <li :for={result <- @failing} class="flex items-center gap-2" data-testid="eval-run-failing">
            <span class={["size-2 flex-none rounded-full", Design.tone(Words.case_tone(result)).dot]}></span>
            <span class="min-w-0 flex-auto truncate font-semibold">{result.name}</span>
            <span class="text-[#6f6d68]">{Words.case_result(result)}</span>
          </li>
        </ul>
      </section>
    </div>
    """
  end
end
