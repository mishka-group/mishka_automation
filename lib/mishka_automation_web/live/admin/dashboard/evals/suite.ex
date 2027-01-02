# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Evals.Suite do
  @moduledoc """
  One eval suite (#69, #242, #328, #329, design board Suite) at
  `/admin/dashboard/automation/evals/:id?tab=`: its name and what it proves, its pill (how many
  cases its newest run passed, or that it is running or has not run yet), how many cases, what a
  failure stops, a strip of the run that runs now or of the newest one that finished, and the tabs
  Cases, Runs and Settings. Every share is said with its counts and a range in words
  (`MishkaAutomation.Evals.Sentences`).

  `:id` is a suite's id, or a part (`knowledge`), which opens the suite that part's subject has on
  the site and makes it the first time a site opens it. A suite the person may not read, or an
  unknown id, reads as "This suite is not here". It belongs to Evals: its crumbs lead there and the
  menu marks Evals. `MishkaAutomation.Settings.Features` (`:evals`) hides it.

  Its tabs are parts of `automation.eval_suite` (`MishkaAutomation.Events.eval_suite_page/0`) on
  `"dashboard:page_parts"`: its own from `MishkaAutomation.Hooks.EvalSuitePage`, and an extension adds its
  own the same way.

    * Who may change it reads what a run costs at most (`MishkaAutomation.Evals.at_most/1`), and the
      suite of a workflow leads to it. `?case=` opens a case's drawer, `?run=` a run's.
    * Add a case opens the form of the suite's subject (`MishkaAutomation.Evals.Subject`,
      `t:case_form/0`), and is pale, with why, for one that has none yet; a case's
      drawer (`MishkaAutomationWeb.Evals.CaseDrawer`) has Run it again, for that case alone, Edit (a case
      written by hand), Fetch it again (one that keeps outside pages), Hold it back or Use it for training again, and
      Remove (asks first).
    * Run it now asks a run as the person, who becomes its reader when it reads as nobody yet.
    * While it runs, its strip says which case it is at and Stop the run ends it (asks first):
      the cases that ran keep their result, and the suite the verdict of its last full run.
    * A run's drawer shows what its reports say and its numbers, against words alone in a hybrid
      run and without the reranker when the site picked one (#243), and its cases that do not pass
      or have no result.
    * **Read your runs** (#331), on a workflow's suite, offers the runs of the workflow
      (`MishkaAutomation.Evals.Candidates.offer/1`) and opens them one at a time
      (`MishkaAutomationWeb.Evals.CandidateDrawer`): good, not good, cannot tell or skip. After ten, or at
      Done for now, each kind of problem that was named is offered as a check
      (`MishkaAutomation.Evals.Page.CheckForm`). The runs a card's answer brought wait under "Wait for
      you" on the Cases tab.
    * Delete this suite, in Settings, removes one a person made; the suite of a part and of a
      workflow stay, and say so.

  Writes are for a person who may change the suite (`MishkaAutomation.Resources.Checks.EvalReach`):
  for Knowledge's, one who manages its memories, and for a workflow's, one who may change it. Whoever
  reads Knowledge reads its suite. A site admin opens their site's suite, a master one of the site
  picked in the head, or any by its id on All sites, where a part asks for the site first.

  Live: it follows the site's suite, cases and runs (`MishkaAutomation.Topics.eval/1`); a run that
  starts shows its banner, and one that finishes its result.

  ## Test ids

  `automation-eval-suite-page`, `eval-suite-not-here`, `eval-suite-pill`,
  `eval-suite-cases-count`, `eval-suite-stops`, `eval-suite-add`, `eval-suite-run`,
  `eval-suite-stop`, `eval-suite-progress`, `eval-suite-part`, `eval-suite-delete`,
  `eval-case-model-window`, `eval-case-model-run`, `eval-suite-banner-<kind>`, `eval-suite-at-most`, `eval-suite-workflow`, `eval-case-window`,
  `eval-case-save`, `eval-case-drawer`, `eval-run-drawer`, `eval-suite-read`, `eval-read-drawer`,
  `eval-check-window`, `eval-check-save`, `eval-check-later`; the case drawer's own in
  `MishkaAutomationWeb.Evals.CaseDrawer`, the tabs' in
  `MishkaAutomationWeb.Evals.SuiteTabs` and the tables' templates.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.eval_suite")}}
  )

  on_mount({MishkaAutomationWeb.RecordSite, :suite})
  on_mount(MishkaCmsCore.Accounts.AdminSite)

  require Ash.Query

  alias MishkaAutomation.{
    EvalCase,
    EvalResult,
    EvalRun,
    Evals,
    EvalSuite,
    Plugins,
    Scope,
    Topics,
    Workflow
  }

  alias MishkaAutomation.Evals.{
    Candidates,
    FromTemplate,
    OfRun,
    OnModel,
    Overview,
    Proposals,
    Publish,
    Sentences,
    UseModel
  }

  alias MishkaAutomation.Evals.Page.{
    CaseModelForm,
    CheckForm,
    ImportForm,
    MarkForm,
    SettingsForm,
    WrongForm
  }

  alias MishkaAutomation.Resources.Checks.EvalReach
  alias MishkaAutomation.Settings.{Features, SiteLimits}

  alias MishkaAutomationWeb.{Components, Design, RecordSite, Routes, SidebarMenu, UIAdapter}

  alias MishkaAutomationWeb.Evals.{
    BesideLive,
    CandidateDrawer,
    CaseDrawer,
    SuiteTabs,
    Using,
    Words
  }

  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Run.Words, as: RunWords
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  alias MishkaCmsCore.Localized

  alias MishkaCmsCoreWeb.Live.Admin.{
    Ask,
    Leave,
    LivePage,
    PageParts,
    RecordPage,
    UrlNames,
    Windows
  }

  alias MishkaGervaz.Toast

  @page MishkaAutomation.Events.eval_suite_page()
  @parts Map.new(EvalSuite.parts(), &{to_string(&1), &1})
  @evals SidebarMenu.permissions("automation.evals")
  @params ~w(tab show q)
  @cases [prefix: "ec", filters: [:show, :q]]
  @case_window "eval-case-window"
  @import_window "eval-import-window"
  @case_drawer "eval-case-drawer"
  @wrong_window "eval-wrong-window"
  @model_window "eval-case-model-window"
  @run_drawer "eval-run-drawer"
  @read_drawer "eval-read-drawer"
  @check_window "eval-check-window"
  @a_sitting 10
  @reading %{read: nil, done: 0, form: nil, round: 0, shipped: 0, named?: false}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    case Features.on?(:evals) do
      true -> {:ok, mounted(socket, id)}
      false -> {:ok, push_navigate(socket, to: Routes.overview_path())}
    end
  end

  defp mounted(socket, id) do
    user = AccessPermissions.with_permissions(socket.assigns.current_user)

    socket
    |> assign(page_title: gettext("Eval suite"), at: id, person: user, reader: user, filters: %{})
    |> assign(evals?: AccessPermissions.match?(user, %{}, permissions: @evals))
    |> assign(window: nil, form_round: 0, opened: nil, drawer: nil, cases_state: nil)
    |> assign(may_manage?: false, may_write?: false, case_form: nil, at_most: nil, current?: nil)
    |> assign(waiting: 0, reading: @reading, proposals: [])
    |> assign(settings_round: 0, other_models: [], asked_case: nil)
    |> Ask.attach()
    |> Windows.attach(start_over: :form_round, inline: ["eval-settings-form"])
    |> Leave.attach(params: ["tab"])
    |> Toast.attach()
    |> load()
    |> priced()
    |> dated()
    |> MishkaAutomationWeb.Live.tables(&Topics.eval/1, &heard/1, halt: false)
  end

  # A run that ended gives the cases a new last result: their table and the open case are read again.
  defp heard(%{assigns: %{suite: before}} = socket) do
    new_socket = load(socket)

    case ended(new_socket.assigns.suite) == ended(before) do
      true -> answered(new_socket, before)
      false -> new_socket |> results_read() |> dated() |> answered(before)
    end
  end

  # The case a person ran on another model is told of once, when it has its result or its run left none.
  defp answered(%{assigns: %{asked_case: %{} = asked, suite: %{} = suite}} = socket, before) do
    kase = read_case(socket, asked.id)
    result = kase && Enum.find(kase.__metadata__[:tried] || [], &(&1.id not in asked.seen))
    over? = tries?(before.current_run, asked.id) and not tries?(suite.current_run, asked.id)

    cond do
      result -> told(socket, asked, kase, result)
      over? -> told(socket, asked)
      true -> socket
    end
  end

  defp answered(socket, _before), do: socket

  defp told(socket, asked) do
    text = gettext(~s("{$case}" got no result on {$model}. The tab Runs says why.), asked.words)
    socket |> assign(:asked_case, nil) |> Toast.push(:warn, text)
  end

  defp told(socket, asked, kase, result) do
    words = Map.put(asked.words, :result, Words.case_result(result))
    text = gettext(~s("{$case}" on {$model}: {$result}), words)

    socket
    |> assign(:asked_case, nil)
    |> tried_shown(kase)
    |> Toast.push(if(result.state == :pass, do: :ok, else: :warn), text)
  end

  # Another run of the suite may end first, while this one waits its turn.
  defp tries?(%{why: "model", asked_for: %{"only" => only}}, id), do: List.wrap(only) == [id]
  defp tries?(_run, _id), do: false

  defp tried_shown(%{assigns: %{drawer: {:case, %{id: id}}}} = socket, %{id: id} = kase),
    do: assign(socket, :drawer, {:case, kase})

  defp tried_shown(socket, _kase), do: socket

  # The newest runs of the suite that are over, the whole one's and one case's, and the one that runs now:
  # a trial of a case on another model is neither of the first two.
  defp ended(%{last_run: last, alone_run: alone, current_run: now}),
    do: {last && last.id, alone && alone.id, now && now.id}

  defp ended(nil), do: nil

  defp results_read(socket) do
    send_update(MishkaGervaz.Table.Web.Live, id: SuiteTabs.cases_table(), gervaz_refresh: true)

    case socket.assigns.drawer do
      {:case, %{id: id}} -> opened(socket, id)
      _closed -> socket
    end
  end

  defp opened(socket, id) do
    case read_case(socket, id) do
      nil -> socket
      kase -> assign(socket, drawer: {:case, kase})
    end
  end

  # What a run may cost at most, off the paint: it reads every example and the models they ask.
  defp priced(%{assigns: %{suite: %EvalSuite{} = suite, may_manage?: true}} = socket) do
    case connected?(socket) do
      true -> MishkaGervaz.Messages.start_async(socket, :at_most, fn -> Evals.at_most(suite) end)
      false -> socket
    end
  end

  defp priced(socket), do: socket

  # Whether its last run tested what runs now, off the paint too.
  defp dated(%{assigns: %{suite: %EvalSuite{last_run: %EvalRun{} = run} = suite}} = socket) do
    case connected?(socket) do
      true ->
        MishkaGervaz.Messages.start_async(socket, :current?, fn ->
          Publish.current?(run, suite)
        end)

      false ->
        socket
    end
  end

  defp dated(socket), do: assign(socket, :current?, nil)

  @impl true
  def handle_async(:current?, {:ok, current?}, socket),
    do: {:noreply, assign(socket, :current?, current?)}

  def handle_async(:at_most, {:ok, at_most}, socket),
    do: {:noreply, assign(socket, :at_most, at_most)}

  def handle_async(_read, {:exit, _reason}, socket), do: {:noreply, socket}

  defp load(%{assigns: %{at: at, person: user}} = socket) do
    case {@parts[at], Helpers.uuid(at), user.site_id} do
      {nil, nil, _site} -> missing(socket, :not_here)
      {nil, id, _site} -> socket |> found(read_suite(user, %{id: id}))
      {part, _id, nil} -> of_every_site(socket, part)
      {part, _id, _site} -> socket |> found(read_suite(user, %{part: part}) || made(user, part))
    end
  end

  # Each site has its own suite of a part, so on All sites the address of a part is the list of them.
  defp of_every_site(socket, part) do
    path = Routes.evals_path(q: Words.part(part))
    socket |> missing(:elsewhere) |> push_navigate(to: path, replace: true)
  end

  defp missing(socket, why),
    do: assign(socket, suite: nil, missing: why, tabs: [], context: %{})

  defp found(socket, nil), do: missing(socket, :not_here)

  # A master on All sites reads one site's suite as that site's reader, so what its tables, forms
  # and presses do is that site's.
  defp found(socket, suite) do
    user = %{socket.assigns.person | site_id: suite.site_id}
    context = %{actor: user, site_id: suite.site_id, record: suite}

    socket
    |> assign(suite: suite, missing: nil, page_title: suite.shown_name, context: context)
    |> assign(reader: user, may_manage?: may_manage?(suite, user), case_form: case_form(suite))
    |> then(&assign(&1, :may_write?, &1.assigns.may_manage? and not rests?(suite)))
    |> assign(tabs: PageParts.all(@page, :tab, context), remedy: remedy(suite))
    |> assign(:trial, trial(suite, user))
    |> waiting()
  end

  # The suite of an archived workflow is read only until the workflow is restored.
  defp rests?(suite), do: match?(%{unready: %{rests?: true}}, suite)

  # A suite that never ran by itself may have been tried on a model, the one in use or another.
  defp trial(%{last_run: %EvalRun{}}, _user), do: nil
  defp trial(suite, user), do: if(OnModel.tries?(suite), do: OnModel.tried(suite, user))

  # How many runs wait to be read, for who may say what they are.
  defp waiting(%{assigns: %{suite: %{kind: :workflow} = suite, may_manage?: true}} = socket),
    do: assign(socket, :waiting, Candidates.waiting(suite, socket.assigns.reader))

  defp waiting(socket), do: assign(socket, :waiting, 0)

  defp remedy(%{unready: nil, could_not: nil}), do: nil

  defp remedy(%{unready: %{rests?: true}, workflow_id: id}),
    do: %{label: gettext("Open its workflow"), path: Routes.workflow_path(id)}

  defp remedy(suite), do: Evals.remedy(suite)

  defp read_suite(user, by) do
    opts = Overview.reader(user)
    EvalSuite |> Ash.Query.for_read(:shown, by, opts) |> Ash.read_one!(opts)
  end

  # The suite of a part is made the first time a site opens it, then read as the person.
  defp made(user, part) do
    with subject when is_binary(subject) <- subject_of(user, part),
         {:ok, _suite} <- Evals.suite(subject, user.site_id) do
      read_suite(user, %{part: part})
    else
      _none -> nil
    end
  end

  defp subject_of(user, part) do
    readable = EvalReach.subjects(user)

    Enum.find_value(Plugins.all(:eval_subjects), fn subject ->
      values = Plugins.values(subject)

      if values.part == part and values.provided and values.key in readable and
           not function_exported?(subject, :step_types, 0),
         do: values.key
    end)
  end

  defp may_manage?(%{kind: :workflow} = suite, user),
    do: Ash.can?({suite, :configure}, user, tenant: suite.site_id)

  defp may_manage?(suite, user), do: suite.subject in EvalReach.subjects(user, true)

  defp case_form(suite) do
    case Plugins.fetch(:eval_subjects, suite.subject) do
      {:ok, subject} -> Plugins.values(subject).case_form
      :error -> nil
    end
  end

  @impl true
  def handle_params(params, uri, socket) do
    filters =
      params |> Map.take(@params) |> Map.reject(fn {_key, value} -> value in [nil, ""] end)

    new_socket =
      socket
      |> left_settings(params)
      |> assign(filters: filters)
      |> assign(cases_state: UrlNames.decode(Map.drop(filters, ["tab"]), uri, EvalCase, @cases))
      |> assign(tab: RecordPage.tab(socket.assigns.tabs, params))
      |> pointed_at(params)

    {:noreply, new_socket}
  end

  # Its form is gone with its tab, and what was typed in it.
  defp left_settings(socket, %{"tab" => "settings"}), do: socket
  defp left_settings(socket, _another_tab), do: assign(socket, :dirty_inline, MapSet.new())

  # An address that names a case or a run opens its drawer: a workflow's own page links to a case, its
  # publish drawer to the run that tried the draft.
  defp pointed_at(%{assigns: %{drawer: nil}} = socket, %{"run" => id}) when is_binary(id) do
    case connected?(socket) and read_run(socket, id) do
      %EvalRun{} = run ->
        socket |> assign(drawer: {:run, run}) |> Windows.open(@run_drawer, :drawer)

      _none ->
        socket
    end
  end

  defp pointed_at(%{assigns: %{drawer: nil}} = socket, %{"case" => id}) when is_binary(id) do
    case connected?(socket) and read_case(socket, id) do
      %EvalCase{} = kase ->
        socket |> assign(drawer: {:case, kase}) |> Windows.open(@case_drawer, :drawer)

      _none ->
        socket
    end
  end

  defp pointed_at(socket, _params), do: socket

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

  def handle_event("eval_stop", _params, %{assigns: %{suite: %{current_run: %{} = run}}} = socket) do
    confirm = [
      title: gettext("Stop this run?"),
      body:
        gettext(
          "Cases that ran keep their result. The suite keeps the verdict of its last full run. This cannot be taken back."
        ),
      tone: :danger,
      confirm_label: gettext("Stop it")
    ]

    {:noreply, Ask.ask(socket, confirm, run, "eval_stopped")}
  end

  def handle_event(
        "eval_stopped",
        _params,
        %{assigns: %{suite: %{current_run: %{id: _id} = run}}} = socket
      ) do
    new_socket =
      case MishkaAutomation.stop_eval_run(run, opts(socket)) do
        {:ok, run} ->
          socket
          |> load()
          |> Toast.push(
            :ok,
            gettext("The run was stopped at case {$done} of {$cases}.",
              done: run.done,
              cases: run.cases
            )
          )

        {:error, _error} ->
          socket
          |> load()
          |> Toast.push(:error, gettext("It could not be stopped. It may be over."))
      end

    {:noreply, new_socket}
  end

  def handle_event(
        "eval_add",
        _params,
        %{assigns: %{suite: %{}, may_write?: true, case_form: form}} = socket
      )
      when not is_nil(form) do
    new_socket =
      socket
      |> assign(window: :case, opened: nil)
      |> update(:form_round, &(&1 + 1))
      |> Windows.open(@case_window)

    {:noreply, new_socket}
  end

  # The link itself brings the file; the page says so, as the other exports of Automation do.
  def handle_event("eval_cases_exported", _params, %{assigns: %{suite: %{} = suite}} = socket) do
    text =
      gettext(
        ".input {$count :number}\n.match $count\none {{The file with {$count} case is ready.}}\n* {{The file with {$count} cases is ready.}}",
        count: suite.cases_count
      )

    {:noreply, Toast.push(socket, :ok, text)}
  end

  def handle_event(
        "eval_import",
        _params,
        %{assigns: %{suite: %{}, may_write?: true}} = socket
      ) do
    new_socket =
      socket
      |> assign(window: :import)
      |> update(:form_round, &(&1 + 1))
      |> Windows.open(@import_window)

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

  def handle_event(
        "eval_case_edit",
        _params,
        %{assigns: %{drawer: {:case, kase}, case_form: form}} = socket
      )
      when not is_nil(form) do
    new_socket =
      socket
      |> Windows.close(@case_drawer)
      |> assign(window: :case, opened: kase)
      |> update(:form_round, &(&1 + 1))
      |> Windows.open(@case_window)

    {:noreply, new_socket}
  end

  def handle_event(
        "eval_case_run",
        _params,
        %{assigns: %{suite: %{current_run: %{}}, drawer: {:case, _kase}}} = socket
      ) do
    {:noreply, Toast.push(socket, :info, gettext("A run is on. Press it again when it is over."))}
  end

  def handle_event(
        "eval_case_run",
        _params,
        %{assigns: %{suite: %{} = suite, drawer: {:case, kase}}} = socket
      ) do
    new_socket =
      case MishkaAutomation.ask_eval_run(suite, %{case_id: kase.id}, opts(socket)) do
        {:ok, _suite} ->
          socket
          |> load()
          |> Toast.push(:ok, gettext("This case runs now. Its result shows here."))

        {:error, _error} ->
          Toast.push(socket, :error, gettext("It could not start. Try again."))
      end

    {:noreply, new_socket}
  end

  def handle_event(
        "eval_case_model",
        _params,
        %{assigns: %{suite: %{current_run: %{}}, drawer: {:case, _kase}}} = socket
      ) do
    {:noreply, Toast.push(socket, :info, gettext("A run is on. Press it again when it is over."))}
  end

  def handle_event(
        "eval_case_model",
        _params,
        %{assigns: %{suite: %{} = suite, may_manage?: true, drawer: {:case, kase}}} = socket
      ) do
    new_socket =
      socket
      |> Windows.close(@case_drawer)
      |> assign(window: :model, opened: kase, other_models: OnModel.other_models(suite))
      |> update(:form_round, &(&1 + 1))
      |> Windows.open(@model_window)

    {:noreply, new_socket}
  end

  def handle_event("eval_settings_discard", _params, socket) do
    new_socket =
      case Windows.inline_dirty?(socket.assigns) do
        true ->
          socket
          |> settings_again()
          |> Toast.push(:info, gettext("Your changes were discarded."))

        false ->
          Toast.push(socket, :info, gettext("There is nothing to discard."))
      end

    {:noreply, new_socket}
  end

  def handle_event(
        "eval_try_model",
        %{"id" => id},
        %{assigns: %{suite: %{} = suite, may_manage?: true}} = socket
      ) do
    new_socket =
      case MishkaAutomation.ask_eval_run(suite, %{model: Helpers.uuid(id)}, opts(socket)) do
        {:ok, _suite} ->
          text =
            gettext("Trying \"{$name}\" on {$model}. No job and no workflow changes.",
              name: suite.shown_name,
              model: model_name(suite, id)
            )

          socket |> load() |> Toast.push(:info, text)

        {:error, error} ->
          Toast.push(socket, :error, MishkaAutomation.Workflow.States.message(error))
      end

    {:noreply, new_socket}
  end

  def handle_event(
        "eval_use_model",
        %{"id" => id},
        %{assigns: %{suite: %{} = suite, may_manage?: true, reader: user}} = socket
      ) do
    new_socket =
      case Enum.find(OnModel.table(suite, user), &(&1.id == id)) do
        nil ->
          Toast.push(socket, :warn, gettext("This model is gone."))

        row ->
          case UseModel.part(suite, %{"model" => id}, user) do
            %{why: why} when is_binary(why) -> Toast.push(socket, :warn, why)
            part -> use_question(socket, row, part)
          end
      end

    {:noreply, new_socket}
  end

  def handle_event(
        "eval_use_model_yes",
        %{"id" => id, "name" => name},
        %{assigns: %{suite: %{} = suite, may_manage?: true, reader: user}} = socket
      ) do
    part = UseModel.part(suite, %{"model" => id}, user)

    {:noreply, socket |> Using.told(part, name, Using.press(part, user)) |> load()}
  end

  def handle_event("eval_case_fetch", _params, %{assigns: %{drawer: {:case, kase}}} = socket) do
    new_socket =
      case MishkaAutomation.fetch_eval_case_again(kase, opts(socket)) do
        {:ok, _kase} ->
          socket
          |> opened(kase.id)
          |> priced()
          |> Toast.push(:ok, gettext("Its next run reads the outside pages again."))

        {:error, _error} ->
          Toast.push(socket, :error, gettext("It could not be changed. Try again."))
      end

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

  def handle_event("eval_case_wrong", _params, %{assigns: %{drawer: {:case, kase}}} = socket) do
    new_socket =
      socket
      |> Windows.close(@case_drawer)
      |> assign(window: :wrong, opened: kase)
      |> update(:form_round, &(&1 + 1))
      |> Windows.open(@wrong_window)

    {:noreply, new_socket}
  end

  def handle_event("eval_case_right", _params, %{assigns: %{drawer: {:case, kase}}} = socket) do
    new_socket =
      case Scope.update(kase, :mark_right, %{}, socket.assigns.reader) do
        {:ok, _right} ->
          socket
          |> Windows.close(@case_drawer)
          |> assign(drawer: nil)
          |> load()
          |> priced()
          |> Toast.push(:ok, gettext("It counts again, from the next run on."))

        {:error, _error} ->
          Toast.push(socket, :error, gettext("It could not be changed. Try again."))
      end

    {:noreply, new_socket}
  end

  def handle_event("eval_case_remove", _params, %{assigns: %{drawer: {:case, kase}}} = socket) do
    confirm = [
      title: gettext("Remove this case?"),
      body:
        gettext(
          "It leaves the suite, and it is kept with its history for {$days} days. A suite with fewer cases proves less.",
          days: SiteLimits.case_days(kase.site_id)
        ),
      tone: :danger,
      confirm_label: gettext("Remove it")
    ]

    {:noreply, Ask.ask(socket, confirm, kase, "eval_case_removed")}
  end

  def handle_event("eval_case_removed", _params, %{assigns: %{drawer: {:case, kase}}} = socket) do
    new_socket =
      case MishkaAutomation.remove_eval_case(kase, [return_destroyed?: true] ++ opts(socket)) do
        {:ok, removed} ->
          socket
          |> Windows.close(@case_drawer)
          |> assign(drawer: nil)
          |> load()
          |> priced()
          |> Toast.push(:ok, gettext("The case is removed."), undo: {:eval_case_back, removed})

        {:error, _error} ->
          Toast.push(socket, :error, gettext("It could not be removed. Try again."))
      end

    {:noreply, new_socket}
  end

  def handle_event("eval_read_runs", _params, %{assigns: %{may_write?: true}} = socket) do
    :ok = Candidates.offer(socket.assigns.suite)
    {:noreply, socket |> assign(:reading, @reading) |> read_next() |> opened_reading()}
  end

  def handle_event("eval_read", %{"id" => id}, %{assigns: %{may_write?: true}} = socket) do
    {:noreply,
     socket |> assign(:reading, @reading) |> read_next(Helpers.uuid(id)) |> opened_reading()}
  end

  def handle_event(
        "eval_read_good",
        _params,
        %{assigns: %{reading: %{read: {:ok, %{candidate: %{why: :picked}}}}}} = socket
      ),
      do: {:noreply, marking(socket, :good)}

  def handle_event(
        "eval_read_good",
        _params,
        %{assigns: %{reading: %{read: {:ok, read}}}} = socket
      ) do
    given = %{input: read.input["start"], reason: read.said}

    new_socket =
      case MishkaAutomation.keep_eval_candidate(read.candidate, :good, given, opts(socket)) do
        {:ok, kept} -> kept_run(socket, kept)
        {:error, error} -> refused_run(socket, error)
      end

    {:noreply, new_socket}
  end

  def handle_event(
        "eval_read_form",
        %{"mark" => mark},
        %{assigns: %{reading: %{read: {:ok, _read}}}} = socket
      ),
      do: {:noreply, marking(socket, if(mark == "good", do: :good, else: :not_good))}

  def handle_event("eval_read_back", _params, %{assigns: %{reading: reading}} = socket) do
    :ok = reading |> CandidateDrawer.form_id() |> Leave.forget()
    {:noreply, assign(socket, :reading, %{reading | form: nil})}
  end

  def handle_event(
        "eval_read_aside",
        %{"why" => why},
        %{assigns: %{reading: %{read: read}}} = socket
      )
      when not is_nil(read) do
    why = if(why == "skipped", do: :skipped, else: :cannot_tell)

    new_socket =
      case MishkaAutomation.put_eval_candidate_aside(candidate(read), why, opts(socket)) do
        {:ok, _aside} -> read_on(socket)
        {:error, error} -> refused_run(socket, error)
      end

    {:noreply, new_socket}
  end

  def handle_event("eval_read_template", _params, %{assigns: %{may_write?: true}} = socket) do
    case FromTemplate.bring(socket.assigns.suite, workflow(socket)) do
      0 ->
        {:noreply, socket}

      added ->
        {:noreply,
         socket
         |> Windows.close(@read_drawer)
         |> load()
         |> priced()
         |> Toast.push(
           :ok,
           gettext(
             ".input {$count :number}\n.match $count\none {{1 example is in the suite.}}\n* {{{$count} examples are in the suite.}}",
             count: added
           )
         )}
    end
  end

  def handle_event("eval_read_done", _params, socket), do: {:noreply, sat(socket)}

  def handle_event("eval_delete", _params, %{assigns: %{suite: %{kind: :made} = suite}} = socket) do
    confirm = [
      title: gettext("Delete \"{$name}\"?", name: suite.shown_name),
      body:
        gettext(
          ".input {$count :number}\n.match $count\none {{Its case, its settings and every result are removed. This cannot be taken back.}}\n* {{Its {$count} cases, its settings and every result are removed. This cannot be taken back.}}",
          count: suite.cases_count
        ),
      tone: :danger,
      confirm_label: gettext("Delete it")
    ]

    {:noreply, Ask.ask(socket, confirm, suite, "eval_deleted")}
  end

  def handle_event("eval_deleted", _params, %{assigns: %{suite: %{} = suite}} = socket) do
    %{person: user} = socket.assigns

    new_socket =
      case Scope.destroy(suite, :remove, user) do
        :ok -> push_navigate(socket, to: back(socket.assigns))
        {:error, _error} -> Toast.push(socket, :error, gettext("It could not be deleted."))
      end

    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp candidate({:ok, %{candidate: candidate}}), do: candidate
  defp candidate({:error, _cleaner, candidate}), do: candidate

  # The run to read now: the one of `id`, else the newest that waits.
  defp read_next(%{assigns: %{suite: suite, reader: user}} = socket, id \\ nil) do
    read =
      with %{} = candidate <- Candidates.next(suite, user, id),
           {:error, cleaner} <- OfRun.read(candidate) do
        {:error, cleaner, candidate}
      end

    update(socket, :reading, &%{&1 | read: read, form: nil})
  end

  # With no run to read and no example yet, the template's own examples are offered.
  defp opened_reading(%{assigns: %{reading: %{read: nil}, suite: %{cases_count: 0}}} = socket) do
    shipped = socket |> workflow() |> FromTemplate.of() |> length()

    socket
    |> waiting()
    |> update(:reading, &Map.put(&1, :shipped, shipped))
    |> Windows.open(@read_drawer, :drawer)
  end

  # What was called wrong is offered as a check again, when the reading was left before it was.
  defp opened_reading(%{assigns: %{reading: %{read: nil}, suite: suite}} = socket) do
    socket
    |> waiting()
    |> update(:reading, &%{&1 | named?: Proposals.any?(suite)})
    |> Windows.open(@read_drawer, :drawer)
  end

  defp opened_reading(socket),
    do: socket |> waiting() |> Windows.open(@read_drawer, :drawer)

  defp workflow(%{assigns: %{suite: suite}} = socket) do
    case Ash.get(Workflow, suite.workflow_id, opts(socket)) do
      {:ok, workflow} -> workflow
      {:error, _gone} -> nil
    end
  end

  defp marking(%{assigns: %{reading: %{read: {:ok, read}}, suite: suite}} = socket, mark) do
    defaults = MarkForm.defaults(read, suite, mark)
    update(socket, :reading, &%{&1 | form: defaults, round: &1.round + 1})
  end

  defp kept_run(socket, kept) do
    text =
      if kept.state == :good,
        do: gettext("Kept as a good example."),
        else: gettext("Kept as an example of what was wrong.")

    socket |> Toast.push(:ok, text) |> read_on()
  end

  defp refused_run(socket, error) do
    text =
      error |> Ash.Error.to_error_class() |> MishkaGervaz.Errors.extract_error_message(EvalRun)

    Toast.push(socket, :error, text)
  end

  # One more is read. Ten are one sitting, then what was named is looked at.
  defp read_on(socket) do
    read = socket |> update(:reading, &%{&1 | done: &1.done + 1}) |> load() |> priced()

    case read.assigns.reading.done do
      @a_sitting -> sat(read)
      _more -> read_next(read)
    end
  end

  defp sat(socket) do
    closed = socket |> Windows.close(@read_drawer) |> assign(:reading, @reading)

    case Proposals.of(socket.assigns.suite) do
      [] -> closed
      proposals -> closed |> assign(proposals: proposals) |> next_check()
    end
  end

  defp next_check(%{assigns: %{proposals: []}} = socket),
    do: socket |> Windows.close(@check_window) |> assign(window: nil)

  defp next_check(socket) do
    socket
    |> assign(window: :check)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(@check_window)
  end

  # Evals for who may open it, else the overview.
  defp back(%{evals?: true}), do: Routes.evals_path()
  defp back(_assigns), do: Routes.overview_path()

  defp patch(socket, changes) do
    query = socket.assigns.filters |> Map.merge(changes) |> UrlNames.query()
    path = Routes.eval_suite_path(socket.assigns.at)
    push_patch(socket, to: (query == "" && path) || path <> "?" <> query)
  end

  defp model_name(suite, id) do
    Enum.find_value(OnModel.models(suite.site_id), gettext("another model"), fn {name, key} ->
      key == id && name
    end)
  end

  # What is known of a model before it goes into the draft.
  defp use_question(%{assigns: %{suite: suite}} = socket, row, part) do
    confirm = [
      title: gettext("Use {$model} for \"{$name}\"?", model: row.name, name: suite.shown_name),
      body: use_text(row, suite) <> " " <> Using.does(part),
      tone: if(row.standing == :above, do: :info, else: :danger),
      confirm_label: Using.label(part)
    ]

    Ask.ask(socket, confirm, suite, "eval_use_model_yes", %{"id" => row.id, "name" => row.name})
  end

  defp use_text(%{run: nil}, _suite),
    do: gettext("It was not tried on these cases, so nobody knows how it does.")

  defp use_text(%{old?: true}, _suite),
    do: gettext("It was tried before the workflow changed. Try it again to be sure.")

  defp use_text(%{run: run}, suite) do
    of = run.cases - run.no_result

    [
      gettext("{$passing} of {$of} cases pass on it.", passing: run.passing, of: of),
      Sentences.bar(run.passing, of, Evals.bar(suite))
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  defp opts(%{assigns: %{reader: user, suite: suite}}), do: [actor: user, tenant: suite.site_id]

  defp read_case(%{assigns: %{suite: %{} = suite, reader: user}}, id),
    do: CaseDrawer.read(suite, id, user)

  defp read_case(_socket, _id), do: nil

  # A run with its cases' results, the ones that do not pass first. Two reads.
  defp read_run(%{assigns: %{suite: %{} = suite}} = socket, id) do
    with {:ok, _uuid} <- Ecto.UUID.cast(id),
         {:ok, %EvalRun{} = run} <-
           EvalRun
           |> Ash.Query.filter(id == ^id and suite_id == ^suite.id)
           |> Ash.Query.load(
             results:
               EvalResult
               |> Ash.Query.deselect([:tries])
               |> Ash.Query.load(:held)
               |> Ash.Query.sort(passed: :asc, name: :asc)
           )
           |> Ash.read_one(opts(socket)) do
      run
    else
      _none -> nil
    end
  end

  defp read_run(_socket, _id), do: nil

  defp marked_tone({:ok, _marked}), do: :ok
  defp marked_tone({:error, _error}), do: :error

  defp marked_text({:ok, %{name: name}}),
    do: gettext("\"{$name}\" is out of the count. The next run leaves it out.", name: name)

  defp marked_text({:error, _error}), do: gettext("It could not be changed. Try again.")

  defp held_text(%{held: true}), do: gettext("Held back. It still runs and counts.")
  defp held_text(_case), do: gettext("It is used for training again.")

  ## What the page hears

  @impl true
  def handle_info(
        {:form_saved, :create, %form{kept: kept}},
        %{assigns: %{case_form: form}} = socket
      ) do
    new_socket =
      socket
      |> Windows.close(@case_window)
      |> assign(window: nil)
      |> load()
      |> priced()
      |> Toast.push(:ok, gettext("Kept \"{$name}\". It runs with the next run.", name: kept.name))

    {:noreply, new_socket}
  end

  def handle_info({:toast_undo, {:eval_case_back, kase}}, socket) do
    new_socket =
      case MishkaAutomation.bring_back_eval_case(kase, opts(socket)) do
        {:ok, _case} ->
          socket |> load() |> priced() |> Toast.push(:info, gettext("The case is back."))

        {:error, _error} ->
          Toast.push(
            socket,
            :warn,
            gettext("It could not be brought back. Another case may have its name now.")
          )
      end

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %ImportForm{kept: kept}}, socket) do
    new_socket =
      socket
      |> Windows.close(@import_window)
      |> assign(window: nil)
      |> load()
      |> priced()
      |> Toast.push(
        :ok,
        gettext("{$added} added, {$replaced} replaced, {$left} left as they were.",
          added: kept.added,
          replaced: kept.replaced,
          left: kept.left
        )
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %MarkForm{kept: kept}}, socket),
    do: {:noreply, kept_run(socket, kept)}

  def handle_info({:form_saved, :create, %CheckForm{}}, socket) do
    new_socket =
      socket
      |> update(:proposals, &Enum.drop(&1, 1))
      |> load()
      |> priced()
      |> Toast.push(:ok, gettext("Noted. The next run looks at it."))
      |> next_check()

    {:noreply, new_socket}
  end

  def handle_info(
        {:form_saved, :create, %WrongForm{reason: reason}},
        %{assigns: %{opened: %{} = kase}} = socket
      ) do
    marked = Scope.update(kase, :mark_wrong, %{wrong_why: reason}, socket.assigns.reader)

    new_socket =
      socket
      |> Windows.close(@wrong_window)
      |> assign(window: nil)
      |> load()
      |> priced()
      |> Toast.push(marked_tone(marked), marked_text(marked))

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, WrongForm}, socket),
    do: {:noreply, socket |> Windows.close(@wrong_window) |> assign(window: nil)}

  def handle_info({:form_cancelled, ImportForm}, socket),
    do: {:noreply, socket |> Windows.close(@import_window) |> assign(window: nil)}

  def handle_info(
        {:form_saved, :create, %SettingsForm{kept: kept}},
        %{assigns: %{suite: before}} = socket
      ) do
    new_socket = socket |> load() |> settings_again() |> priced()
    {tone, text} = settings_said(before, kept, new_socket.assigns.suite)

    {:noreply, Toast.push(new_socket, tone, text)}
  end

  def handle_info(
        {:form_saved, :create, %CaseModelForm{model: id}},
        %{assigns: %{opened: %{} = kase, other_models: models}} = socket
      ) do
    model = Enum.find_value(models, id, fn {name, model_id} -> model_id == id && name end)
    words = %{case: kase.name, model: model}
    seen = Enum.map(kase.__metadata__[:tried] || [], & &1.id)

    text =
      gettext(
        ~s("{$case}" runs on {$model}. The result shows here, under "On other models".),
        words
      )

    new_socket =
      socket
      |> Windows.close(@model_window)
      |> assign(window: nil, asked_case: %{id: kase.id, seen: seen, words: words})
      |> load()
      |> Windows.open(@case_drawer, :drawer)
      |> Toast.push(:info, text)

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, CaseModelForm}, socket),
    do: {:noreply, socket |> Windows.close(@model_window) |> assign(window: nil)}

  def handle_info({:form_cancelled, form}, %{assigns: %{case_form: form}} = socket),
    do: {:noreply, socket |> Windows.close(@case_window) |> assign(window: nil)}

  def handle_info(
        %Phoenix.Socket.Broadcast{topic: "automation:eval_" <> _rest} = message,
        socket
      ),
      do: {:noreply, LivePage.heard_row(socket, message, %{}, &heard/1)}

  def handle_info(_message, socket), do: {:noreply, socket}

  # The settings form drawn anew, with what the suite holds.
  defp settings_again(socket),
    do: socket |> update(:settings_round, &(&1 + 1)) |> assign(:dirty_inline, MapSet.new())

  @kept ~w(name proves bar stops runs_on after_changes tries cap reader_id)a

  defp settings_said(before, kept, suite) do
    case Map.take(before, @kept) == Map.take(kept, @kept) do
      true ->
        {:info, gettext("Nothing changed.")}

      false ->
        {:ok, gettext("The settings of \"{$name}\" are saved.", name: suite.shown_name)}
    end
  end

  ## Drawing

  # The page of what the suite checks, for who may open it.
  defp part_page(%{kind: :part, part: part}, user) do
    with {entry, path, label} <- page_of(part),
         true <- SidebarMenu.opens?(user, entry) do
      %{path: path, label: label}
    else
      _none -> nil
    end
  end

  defp part_page(_suite, _user), do: nil

  defp page_of(:steps),
    do: {"automation.workflows", Routes.workflows_path(), gettext("Open Workflows")}

  defp page_of(:tools),
    do: {"automation.library", Routes.library_path(), gettext("Open the Library")}

  defp page_of(:bots), do: {"automation.bots", Routes.bots_path(), gettext("Open Bots")}

  defp page_of(:knowledge),
    do: {"automation.knowledge", Routes.knowledge_path(), gettext("Open Knowledge")}

  defp page_of(:hub), do: {"automation.hub", Routes.hub_path(), gettext("Open the MCP hub")}

  defp page_of(:coding),
    do: {"automation.agents", Routes.agents_path(), gettext("Open Coding agents")}

  defp page_of(:checks),
    do: {"automation.checks", Routes.checks_path(), gettext("Open Checks and learning")}

  defp page_of(:safety),
    do: {"automation.trust", Routes.trust_path(), gettext("Open Autonomy levels")}

  defp page_of(_builder_or_other), do: nil

  @impl true
  def render(%{suite: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-eval-suite-page">
      <RecordPage.not_here
        :if={@missing == :not_here}
        title={gettext("This suite is not here")}
        text={
          RecordSite.why(
            @current_user,
            gettext("It may have been deleted, or the address may be wrong.")
          )
        }
        back={(@evals? && gettext("Back to Evals")) || gettext("Back to Automation")}
        navigate={back(assigns)}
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
      |> assign(:pill, pill(suite, last, assigns.trial))
      |> assign(:cannot, Words.cannot(suite))
      |> assign(
        :tab_links,
        RecordPage.tab_links(
          assigns.tabs,
          suite,
          Routes.eval_suite_path(assigns.at),
          Map.take(assigns.filters, ["tab"])
        )
      )
      |> assign(
        :part_context,
        Map.merge(assigns.context, %{
          filters: assigns.filters,
          cases_state: assigns.cases_state,
          may_manage?: assigns.may_write?,
          form_round: assigns.settings_round,
          settings_dirty?: Windows.inline_dirty?(assigns),
          at: assigns.at,
          waiting: assigns.waiting,
          tried: if(is_nil(last), do: tried_run(assigns.trial))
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
        title={@suite.shown_name}
        trail={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          SidebarMenu.crumb(@current_user, "automation.trust"),
          Map.merge(
            %{label: gettext("Evals")},
            (@evals? && %{navigate: Routes.evals_path()}) || %{}
          ),
          %{label: @suite.shown_name}
        ]}
        title_class={Components.serif_font()}
        testid="eval-suite"
      >
        <:pill>
          <Components.pill entry={@pill} testid="eval-suite-pill" />
          <Components.chip
            :if={@current? == false}
            title={
              gettext("The workflow, a model, a skill or a lesson changed since its last full run.")
            }
            testid="eval-suite-out-of-date"
          >
            {gettext("Out of date")}
          </Components.chip>
          <Components.chip testid="eval-suite-part">{Words.part(@suite.part)}</Components.chip>
          <Components.site_label :if={is_nil(@person.site_id)} name={@suite.site.name} />
          <Components.chip testid="eval-suite-cases-count">
            {gettext(".input {$count :number}\n.match $count\none {{1 case}}\n* {{{$count} cases}}",
              count: @suite.cases_count
            )}
          </Components.chip>
          <Components.chip testid="eval-suite-stops">
            {gettext("A failure stops: {$what}", what: Words.stops(@suite.stops))}
          </Components.chip>
          <Components.chip
            :if={@at_most}
            title={
              (@at_most == :unpriced && Words.unpriced()) ||
                gettext("A page it has not read yet counts as a long one.")
            }
            testid="eval-suite-at-most"
          >
            {(@at_most == :unpriced && gettext("What a run costs isn't known")) ||
              gettext("A run costs at most {$cost}", cost: Words.cost(@at_most))}
          </Components.chip>
        </:pill>
        <:sub>{@suite.proves}</:sub>
        <:actions :if={@suite.kind == :workflow or @may_manage? or part_page(@suite, @current_user)}>
          <Components.action_button
            :if={page = part_page(@suite, @current_user)}
            class="h-10!"
            navigate={page.path}
            data-testid="eval-suite-part-page"
          >
            {page.label}
          </Components.action_button>
          <Components.action_button
            :if={@suite.kind == :workflow}
            class="h-10!"
            navigate={Routes.workflow_path(@suite.workflow_id, "checks")}
            data-testid="eval-suite-workflow"
          >
            {gettext("Open the workflow")}
          </Components.action_button>
          <span :if={@may_write?} class="flex flex-col items-start gap-1">
            <Components.action_button
              class="h-10!"
              icon="plus"
              phx-click="eval_add"
              disabled={is_nil(@case_form)}
              data-testid="eval-suite-add"
            >
              {gettext("Add a case")}
            </Components.action_button>
            <span
              :if={is_nil(@case_form)}
              class="text-[11.5px] font-medium text-[#6f6d68]"
              data-testid="eval-suite-add-why"
            >
              {gettext("Its cases are not written by hand")}
            </span>
          </span>
          <Components.action_button
            :if={@may_write? and @suite.kind == :workflow}
            class="h-10!"
            icon="eye"
            phx-click="eval_read_runs"
            phx-disable-with={gettext("Looking…")}
            data-testid="eval-suite-read"
          >
            {gettext("Read your runs")}
          </Components.action_button>
          <Components.action_button
            :if={@may_manage?}
            variant={:primary}
            class="h-10!"
            icon="play"
            why={@cannot}
            phx-click="eval_run_now"
            phx-disable-with={gettext("Starting…")}
            data-testid="eval-suite-run"
          >
            {gettext("Run it now")}
          </Components.action_button>
        </:actions>
        <.banner
          suite={@suite}
          last={@last}
          trial={@trial}
          running={@running}
          remedy={@remedy}
          may?={@may_manage?}
        />
        <RecordPage.tabs
          tabs={@tab_links}
          tab={@tab && @tab.key}
          guard={Windows.inline_dirty?(assigns)}
        />
        <PageParts.part
          :if={@tab}
          part={@tab}
          id={"eval-suite-tab-" <> @tab.key}
          record={@suite}
          context={@part_context}
        />
      </RecordPage.frame>

      <.case_window
        :if={@window == :case and @case_form}
        resource={@case_form}
        round={@form_round}
        user={@reader}
        suite={@suite}
        kase={@opened}
      />

      <.wrong_window :if={@window == :wrong} round={@form_round} user={@reader} kase={@opened} />

      <.model_window
        :if={@window == :model}
        round={@form_round}
        user={@reader}
        suite={@suite}
        kase={@opened}
        models={@other_models}
      />

      <.import_window :if={@window == :import} round={@form_round} user={@reader} suite={@suite} />

      <Windows.drawer
        id="eval-case-drawer"
        title={(match?({:case, _}, @drawer) && elem(@drawer, 1).name) || ""}
        sub={gettext("A case")}
        icon="hero-check-badge"
      >
        <CaseDrawer.case_drawer
          :if={match?({:case, _}, @drawer)}
          suite={@suite}
          kase={elem(@drawer, 1)}
          may?={@may_write?}
          edits?={not is_nil(@case_form)}
          user={@reader}
        />
      </Windows.drawer>

      <Windows.drawer
        id="eval-run-drawer"
        title={(match?({:run, _}, @drawer) && Words.result(elem(@drawer, 1))) || ""}
        sub={(match?({:run, _}, @drawer) && Evals.why(@suite.subject, elem(@drawer, 1).why)) || ""}
        icon="hero-play"
      >
        <.run_drawer :if={match?({:run, _}, @drawer)} suite={@suite} run={elem(@drawer, 1)} />
      </Windows.drawer>

      <Windows.drawer
        id="eval-read-drawer"
        title={reading_title(@reading.read)}
        sub={reading_sub(@reading, @waiting)}
        icon="hero-eye"
      >
        <CandidateDrawer.body reading={@reading} suite={@suite} user={@reader} />
      </Windows.drawer>

      <.check_window
        :if={@window == :check and @proposals != []}
        round={@form_round}
        user={@reader}
        suite={@suite}
        proposals={@proposals}
      />

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp reading_title({:ok, %{candidate: %{run: run}}}),
    do: gettext("Run {$number}", number: RunWords.number(run))

  defp reading_title({:error, _cleaner, _candidate}), do: gettext("A run")
  defp reading_title(nil), do: gettext("Read your runs")

  defp reading_sub(%{read: nil}, _waiting), do: gettext("Say which runs were good")

  defp reading_sub(%{done: done}, waiting),
    do: gettext("{$done} read, {$waiting} wait", done: done, waiting: waiting)

  defp loaded(%Ash.NotLoaded{}), do: nil
  defp loaded(value), do: value

  defp pill(suite, last, trial) do
    {tone, label} = standing(%{suite | current_run: loaded(suite.current_run)}, last, trial)
    tone |> Design.tone() |> Map.merge(%{label: label, pulse: nil})
  end

  defp standing(%{current_run: %{}}, _last, _trial), do: {:info, gettext("Running…")}

  defp standing(suite, last, trial) do
    cond do
      emptied?(suite, last) -> {:mute, gettext("No case")}
      is_map(suite.unready) or is_binary(suite.could_not) -> {:mute, gettext("Not checked")}
      is_map(last) -> {Words.tone(last), Words.result(last)}
      is_tuple(trial) -> tried(trial)
      true -> {:mute, gettext("Not run yet")}
    end
  end

  defp tried_run({_which, run}), do: run
  defp tried_run(nil), do: nil

  defp tried({:in_use, run}), do: {trial_tone(run), Words.result(run)}
  defp tried({:some, _run}), do: {:mute, gettext("Not every model in use tried")}
  defp tried({:other, _run}), do: {:mute, gettext("Model in use not tried")}

  defp trial_tone(run), do: Words.tone(%{run | state: :done})

  # It ran, or could not, and every case was taken away since. One that never ran is a new one.
  defp emptied?(%{cases_count: 0} = suite, last),
    do: not gone?(suite) and (is_map(last) or is_binary(suite.could_not))

  defp emptied?(_suite, _last), do: false

  defp gone?(%{unready: %{gone?: gone?}}), do: gone?
  defp gone?(_ready), do: false

  attr(:suite, :map, required: true)
  attr(:last, :map, default: nil)
  attr(:trial, :any, default: nil, doc: "`MishkaAutomation.Evals.OnModel.tried/2`")
  attr(:running, :map, default: nil)
  attr(:remedy, :map, default: nil)
  attr(:may?, :boolean, default: false)

  defp banner(%{running: %{}} = assigns) do
    run = assigns.running
    share = if(run.cases > 0, do: div(run.done * 100, run.cases), else: 0)
    assigns = assign(assigns, share: share, left: Words.left(run))

    ~H"""
    <Components.banner tone={:info} icon="play" testid="eval-suite-banner-running">
      <span>
        {gettext("Running case {$at} of {$cases}: {$why}",
          at: min(@running.done + 1, @running.cases),
          cases: @running.cases,
          why: Evals.why(@suite.subject, @running.why)
        )}
      </span>
      <span :if={@left} class={["ms-2 text-[11.5px]", Components.mono_font()]}>{@left}</span>
      <span
        role="progressbar"
        aria-label={gettext("Cases that ran")}
        aria-valuemin="0"
        aria-valuemax={@running.cases}
        aria-valuenow={@running.done}
        class="mt-2 block h-1.5 overflow-hidden rounded bg-[#e4e2f7]"
        data-testid="eval-suite-progress"
      >
        <span class="block h-full rounded bg-[#6d69e6]" style={"width: #{@share}%"}></span>
      </span>
      <:actions :if={@may?}>
        <Components.action_button
          variant={:danger_outline}
          icon="stop"
          phx-click="eval_stop"
          data-testid="eval-suite-stop"
        >
          {gettext("Stop the run")}
        </Components.action_button>
      </:actions>
    </Components.banner>
    """
  end

  defp banner(%{suite: %{unready: %{}}} = assigns) do
    ~H"""
    <Components.banner tone={:mute} icon="info" testid="eval-suite-banner-unready">
      {unready_text(@suite.unready)}
      <:actions :if={@may? and @remedy != nil}>
        <.remedy_button remedy={@remedy} />
      </:actions>
    </Components.banner>
    """
  end

  defp banner(%{suite: %{could_not: why}} = assigns) when is_binary(why) do
    ~H"""
    <Components.banner tone={:warn} icon="warn" testid="eval-suite-banner-could-not">
      {gettext("Not checked, since its last run could not run: {$why}", why: @suite.could_not)}
      <span :if={@last} data-testid="eval-suite-before">
        {gettext("The last time it ran, {$result}.", result: Words.result(@last))}
      </span>
      <:actions :if={@may?}>
        <.remedy_button :if={@remedy} remedy={@remedy} />
        <Components.action_button
          :if={is_nil(@remedy) and @suite.cases_count > 0}
          icon="play"
          phx-click="eval_run_now"
          phx-disable-with={gettext("Starting…")}
          data-testid="eval-suite-again"
        >
          {gettext("Run it again")}
        </Components.action_button>
      </:actions>
    </Components.banner>
    """
  end

  defp banner(%{last: nil, suite: %{cases_count: 0}} = assigns) do
    ~H"""
    <Components.banner tone={:mute} icon="info" testid="eval-suite-banner-fresh">
      {gettext(
        "No case yet, so nothing is checked. A case is one example: something you ask, and what a good answer has. Add a few, then run them."
      )}
    </Components.banner>
    """
  end

  defp banner(%{suite: %{cases_count: 0}} = assigns) do
    ~H"""
    <Components.banner tone={:mute} icon="info" testid="eval-suite-banner-empty">
      {gettext("It has no case left, so nothing is checked. What its past runs said is kept.")}
    </Components.banner>
    """
  end

  defp banner(%{last: nil, trial: {_which, %EvalRun{}}} = assigns) do
    ~H"""
    <Components.banner tone={:mute} icon="info" testid="eval-suite-banner-trial">
      {trial_said(@trial)}
    </Components.banner>
    """
  end

  defp banner(%{last: nil} = assigns) do
    ~H"""
    <Components.banner tone={:mute} icon="info" testid="eval-suite-banner-fresh">
      {gettext("It has not run yet. Run it once to see where it stands.")}
    </Components.banner>
    """
  end

  defp banner(assigns) do
    said = Words.said(assigns.last, assigns.suite) ++ List.wrap(Words.alone(assigns.suite))
    assigns = assign(assigns, :said, said)

    ~H"""
    <Components.banner
      tone={Words.tone(@last)}
      icon={if(Words.tone(@last) == :ok, do: "check", else: "warn")}
      testid={if(@last.passed, do: "eval-suite-banner-passed", else: "eval-suite-banner-below")}
    >
      {Enum.join(@said, " ")}
    </Components.banner>
    """
  end

  defp trial_said({which, run}) do
    about = [
      model: run.model,
      when: WorkflowParts.ago(run.finished_at),
      passing: run.passing,
      of: run.cases - run.no_result
    ]

    case which do
      :in_use ->
        gettext(
          "The model in use was tried by hand. {$model}, {$when}: {$passing} of {$of} cases passed.",
          about
        )

      :some ->
        gettext(
          "Not every model in use has been tried yet. {$model} was, {$when}: {$passing} of {$of} cases passed. Run it now to try them all.",
          about
        )

      :other ->
        gettext(
          "The model in use has not been tried yet. {$model} was, {$when}: {$passing} of {$of} cases passed. Run it now to try the model in use.",
          about
        )
    end
  end

  attr(:remedy, :map, required: true)

  defp remedy_button(assigns) do
    ~H"""
    <Components.action_button navigate={@remedy.path} data-testid="eval-suite-remedy">
      {@remedy.label}
    </Components.action_button>
    """
  end

  defp unready_text(%{gone?: true}),
    do: gettext("What it tests is not installed any more. Its past runs are kept.")

  defp unready_text(%{rests?: true}),
    do:
      gettext(
        "Its workflow is archived, so its cases rest: they don't run, by hand or at night, count in no number and can't be changed. Restore the workflow and they go on."
      )

  defp unready_text(%{why: why}),
    do:
      gettext("Not checked: {$why}. It runs once that is there, and nothing here says it passes.",
        why: why
      )

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:kase, :map, required: true)

  defp wrong_window(assigns) do
    assigns = assign(assigns, form_id: "eval-wrong-form-#{assigns.round}")

    ~H"""
    <UIAdapter.window
      id="eval-wrong-window"
      icon="flag"
      title={gettext("This example is wrong")}
      sub={@kase.name}
      request_close={Windows.ask_close("eval-wrong-window")}
      class="sm:w-[min(520px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={WrongForm}
        current_user={@user}
        submit={:external}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button phx-click={Windows.ask_close("eval-wrong-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          phx-disable-with={gettext("Saving…")}
          data-testid="eval-wrong-save"
        >
          {gettext("Leave it out")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:suite, :map, required: true)
  attr(:kase, :map, required: true)
  attr(:models, :list, required: true)

  defp model_window(assigns) do
    assigns = assign(assigns, form_id: "eval-case-model-form-#{assigns.round}")

    ~H"""
    <UIAdapter.window
      id="eval-case-model-window"
      icon="beaker"
      title={gettext("Run this case on another model")}
      sub={gettext("One run, to compare. It changes nothing about which model is in use.")}
      request_close={Windows.ask_close("eval-case-model-window")}
      class="sm:w-[min(560px,calc(100vw-48px))]"
    >
      <p class="m-0 mb-3 text-[12.5px] font-bold text-[#17161a] [overflow-wrap:anywhere]">
        {@kase.name}
      </p>
      <.live_component
        :if={@models != []}
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={CaseModelForm}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={%{suite_id: @suite.id, site_id: @suite.site_id, case_id: @kase.id, models: @models}}
      />
      <Components.drawer_note :if={@models == []} tone={:info} testid="eval-case-model-none">
        {gettext(
          "This site has no other model that passed Safety, and one that is in use is not offered. Connect another one, then try Safety on it, on its Models tab."
        )}
      </Components.drawer_note>
      <:footer>
        <Components.action_button
          :if={@models == []}
          navigate={Routes.settings_path("models")}
          data-testid="eval-case-model-connect"
        >
          {gettext("Connect a model")}
        </Components.action_button>
        <Components.action_button
          :if={@models == []}
          navigate={Routes.eval_suite_path("safety", "models")}
          data-testid="eval-case-model-safety"
        >
          {gettext("Open Safety")}
        </Components.action_button>
        <span class="flex-auto"></span>
        <Components.action_button phx-click={Windows.ask_close("eval-case-model-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          :if={@models != []}
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          phx-disable-with={gettext("Starting…")}
          data-testid="eval-case-model-run"
        >
          {gettext("Run it")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  attr(:round, :integer, required: true)
  attr(:resource, :atom, required: true)
  attr(:user, :map, required: true)
  attr(:suite, :map, required: true)
  attr(:kase, :map, default: nil)

  defp case_window(%{suite: suite, resource: resource} = assigns) do
    defaults =
      assigns.kase
      |> resource.defaults(%{suite: suite, actor: assigns.user})
      |> Map.merge(%{suite_id: suite.id, site_id: suite.site_id})

    assigns =
      assign(assigns, form_id: "eval-case-form-#{assigns.round}", defaults: defaults)

    ~H"""
    <UIAdapter.window
      id="eval-case-window"
      icon="plus"
      title={(@kase && gettext("Edit the case")) || gettext("Add a case")}
      sub={@resource.says()}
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

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:suite, :map, required: true)

  defp import_window(assigns) do
    ~H"""
    <UIAdapter.window
      id="eval-import-window"
      icon="upload"
      title={gettext("Import cases")}
      sub={gettext("Each case is checked as one you type.")}
      request_close={Windows.ask_close("eval-import-window")}
      class="sm:w-[min(560px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={"eval-import-form-#{@round}"}
        resource={ImportForm}
        current_user={@user}
        submit={:external}
        defaults={%{suite_id: @suite.id, site_id: @suite.site_id}}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button phx-click={Windows.ask_close("eval-import-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={"eval-import-form-#{@round}-form"}
          phx-disable-with={gettext("Importing…")}
          data-testid="eval-import-save"
        >
          {gettext("Import cases")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  defp more_kinds(0), do: nil

  defp more_kinds(left),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 more kind after this}}\n* {{{$count} more kinds after this}}",
        count: left
      )

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:suite, :map, required: true)
  attr(:proposals, :list, required: true)

  defp check_window(%{proposals: [proposal | others], suite: suite} = assigns) do
    assigns =
      assign(assigns,
        proposal: proposal,
        left: length(others),
        form_id: "eval-check-form-#{assigns.round}",
        defaults: CheckForm.defaults(proposal, suite)
      )

    ~H"""
    <UIAdapter.window
      id="eval-check-window"
      icon="check"
      title={gettext("Make a check for \"{$problem}\"?", problem: @proposal.problem)}
      sub={
        gettext(
          ".input {$count :number}\n.match $count\none {{You named it for 1 run.}}\n* {{You named it for {$count} runs.}}",
          count: @proposal.runs
        )
      }
      request_close={Windows.ask_close("eval-check-window")}
      class="sm:w-[min(600px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={CheckForm}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={@defaults}
      />
      <:footer>
        <span class="flex-auto text-[12px] font-medium text-[#6f6d68]">
          {more_kinds(@left)}
        </span>
        <Components.action_button
          phx-click={Windows.ask_close("eval-check-window")}
          data-testid="eval-check-later"
        >
          {gettext("Later")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          phx-disable-with={gettext("Saving…")}
          data-testid="eval-check-save"
        >
          {gettext("Save it")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  attr(:suite, :map, required: true)
  attr(:run, :map, required: true)

  defp run_drawer(assigns) do
    results = loaded(assigns.run.results) || []
    ranks = assigns.run.report["knowledge.ranks"]

    assigns =
      assigns
      |> assign(:results, results)
      |> assign(:tried, Words.tried(assigns.run, results))
      |> assign(:failing, Enum.reject(results, & &1.passed))
      |> assign(:beside?, results != [] and is_map(assigns.run.report["publish"]))
      |> assign(:said, Words.said(assigns.run, assigns.suite))
      |> assign(:ranks, ranks)
      |> assign(:words, ranks && ranks["words"])
      |> assign(:unranked, ranks && ranks["unranked"])

    ~H"""
    <div class="flex flex-col gap-3 text-[12.5px]" data-testid="eval-run-drawer-body">
      <Components.drawer_note :if={@run.state == :failed} tone={:danger}>
        {@run.failure}
      </Components.drawer_note>
      <Components.drawer_note :if={@run.state == :stopped} tone={:warn}>
        {@run.failure} {gettext("The suite keeps the verdict of its last full run.")}
      </Components.drawer_note>
      <p :for={sentence <- @said} class="m-0 font-semibold" data-testid="eval-run-said">
        {sentence}
      </p>
      <p
        :for={gate <- not_open(@run)}
        class="m-0 font-semibold text-[#8a5a00]"
        data-testid="eval-run-gate"
      >
        {gate}
      </p>
      <p
        :if={@run.state not in [:done, :apart]}
        class="m-0 font-semibold text-[#17161a]"
        data-testid="eval-run-tried"
      >
        {@tried}
      </p>
      <dl
        :if={@run.state in [:done, :apart]}
        class={[
          "m-0 grid gap-x-4 gap-y-1.5",
          (@unranked && "grid-cols-[1fr_auto_auto_auto]") || "grid-cols-[1fr_auto_auto]"
        ]}
      >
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
        <dd class="m-0 font-bold">
          {Localized.number(@run.passing)} / {Localized.number(@run.cases - @run.no_result)}
        </dd>
        <dd class="m-0">
          {@words && "#{Localized.number(@words["passing"])} / #{Localized.number(@words["cases"])}"}
        </dd>
        <dd :if={@unranked} class="m-0">
          {"#{Localized.number(@unranked["passing"])} / #{Localized.number(@unranked["cases"])}"}
        </dd>
        <dt :if={@ranks} class="font-medium text-[#6f6d68]">{gettext("Recall at three")}</dt>
        <dd :if={@ranks} class="m-0 font-bold">{Words.share(@ranks["recall_3"])}</dd>
        <dd :if={@ranks} class="m-0">{@words && Words.share(@words["recall_3"])}</dd>
        <dd :if={@unranked} class="m-0">{Words.share(@unranked["recall_3"])}</dd>
        <dt :if={@ranks} class="font-medium text-[#6f6d68]">{gettext("Recall at ten")}</dt>
        <dd :if={@ranks} class="m-0 font-bold">{Words.share(@ranks["recall_10"])}</dd>
        <dd :if={@ranks} class="m-0">{@words && Words.share(@words["recall_10"])}</dd>
        <dd :if={@unranked} class="m-0">{Words.share(@unranked["recall_10"])}</dd>
        <dt :if={@ranks} class="font-medium text-[#6f6d68]">{gettext("MRR")}</dt>
        <dd :if={@ranks} class="m-0 font-bold">{Words.mrr(@ranks["mrr"])}</dd>
        <dd :if={@ranks} class="m-0">{@words && Words.mrr(@words["mrr"])}</dd>
        <dd :if={@unranked} class="m-0">{Words.mrr(@unranked["mrr"])}</dd>
        <dt class="font-medium text-[#6f6d68]">{gettext("Got worse")}</dt>
        <dd class="m-0 font-bold">{Localized.number(@run.worse)}</dd>
        <dd class="m-0"></dd>
        <dd :if={@unranked} class="m-0"></dd>
      </dl>
      <p
        :if={@results != [] and @run.about["reranker"]}
        class="m-0 text-[#6f6d68]"
        data-testid="eval-run-reranker"
      >
        {gettext("Reranker: {$reranker}", reranker: @run.about["reranker"])}
      </p>
      <p :if={@results != []} class="m-0 text-[#6f6d68]" data-testid="eval-run-model">
        {gettext("Model: {$model} · {$time}",
          model: @run.model || (@ranks && gettext("words alone")) || gettext("none was needed"),
          time: Words.time(@run.ms)
        )}
      </p>
      <.live_component
        :if={@beside?}
        module={BesideLive}
        id="eval-run-beside"
        run={@run}
        suite={@suite}
      />
      <section :if={@failing != [] and not @beside?}>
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

  # What a gate that did not open says of the run.
  defp not_open(run),
    do: for({_gate, %{"said" => said, "why" => why}} <- run.gates, said != "open", do: why)
end
