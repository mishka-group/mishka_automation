# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Evals.Index do
  @moduledoc """
  Evals (#43, #329, design board Evals) at `/admin/dashboard/automation/evals?filter=&q=`: every
  suite of the site, one for each AI part and each workflow with an AI step and the ones a person
  made, with how each did; the five numbers over them; the run of every suite; what got worse; when
  they run.

  Everything is read as the person on the page, so a part they may not read has no row here and is in
  no number (`MishkaAutomation.Resources.Checks.EvalReach`). A site admin reads their site, a master
  the picked one. On All sites a master reads every site, each row, run and example with its site, and may
  narrow the page to one (`?site=`, the Site filter); what starts something asks for the site in its
  window, the last full run is one row a site, and a run or a trial is stopped on its own site. The page
  opens with Evals' own permission.

    * The numbers (`MishkaAutomation.Evals.Overview.numbers/1`) and the newest run of every suite
      (`full/1`) are read off the first paint, each on its own (`start_async/3`). The suites that are
      not there yet are made first (`MishkaAutomation.Evals.Provide`), so a part and a workflow have
      their row the first time a person looks.
    * The table is a gervaz table (`MishkaAutomation.EvalSuite`, `:eval_suites`), a stream read twenty
      at a time, its words and its view (`filter`: `parts`, `failing`, `plugins`, `workflows`) in the
      address.
    * **New suite** makes one of the person's own (`MishkaAutomation.Evals.Page.SuiteForm`);
      **Run every suite** asks first and starts a `MishkaAutomation.EvalFullRun`, whose strip has
      **Stop the run**; a row's button runs that suite alone, and its end is a toast here.
    * **Try a model** (#334) runs the suites a person picks on another model
      (`MishkaAutomation.Evals.Page.TrialForm`) and changes nothing; its card shows each suite's share on
      each model (`MishkaAutomation.Evals.OnModel.matrix/2`). `?try=<model>&job=<job>`, the settings' "Try
      it first", opens its form filled in.
    * **Change** under "When they run" keeps the site's night (`MishkaAutomation.Evals.Page.WhenForm`)
      for a person with Automation's settings.

  `MishkaAutomation.Settings.Features` (`:evals`) hides the page.

  Live: it follows the site's suites, cases, runs, full runs and workflows
  (`MishkaAutomation.Topics.evals/1`). Each change says what it moves
  (`MishkaAutomationWeb.Evals.Heard`), read again a burst together, at most once every two seconds
  (`MishkaAutomationWeb.Live.Refresh`).

  ## Test ids

  `automation-evals-page`, `evals-new`, `evals-run-all`, `evals-error`, `evals-new-window`,
  `evals-new-save`, `evals-site` (the Site filter), `evals-run-window`, `evals-run-save`, `evals-trial-window`, `evals-trial-save`, `evals-when-window`, `evals-when-save`; the blocks' own in
  `MishkaAutomationWeb.Evals.Parts` and the rows' in `MishkaAutomationWeb.Templates.EvalSuites`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.evals")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{EvalFullRun, Evals, EvalSuite, Plugins, Scope, Topics}
  alias MishkaAutomation.Evals.{FullRuns, Night, OnModel, Overview, Provide, UseModel}
  alias MishkaAutomation.Evals.Page.{RunForm, SuiteForm, TrialForm, WhenForm}
  alias MishkaAutomation.Settings.Features
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu, UIAdapter}
  alias MishkaAutomationWeb.Control.SitePick
  alias MishkaAutomationWeb.Evals.{Heard, Parts, Using, Words}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, UrlNames, Windows}
  alias MishkaGervaz.Table.Web.Live, as: Table
  alias MishkaGervaz.Toast

  @names [prefix: "es", filters: [:view, :q]]
  @views ~w(parts failing plugins workflows)
  @new_window "evals-new-window"
  @when_window "evals-when-window"
  @trial_window "evals-trial-window"
  @run_window "evals-run-window"
  @drawer "evals-drawer"
  @settings ["admin:dashboard:automation:settings"]
  @listed 10

  @impl true
  def mount(_params, _session, socket) do
    case Features.on?(:evals) do
      true -> {:ok, mounted(socket)}
      false -> {:ok, push_navigate(socket, to: Routes.overview_path())}
    end
  end

  defp mounted(socket) do
    user = AccessPermissions.with_permissions(socket.assigns.current_user)

    socket
    |> assign(page_title: gettext("Evals"), reader: user, view: "parts", q: nil, url_state: nil)
    |> assign(person: user, every_site?: is_nil(user.site_id), site: nil)
    |> assign(numbers: nil, full: nil, failed?: false, closed: nil, drawer: nil, asked: %{})
    |> assign(fulls: nil, listed: @listed)
    |> assign(matrix: nil, trial: nil, closed_trial: nil, tries: nil)
    |> assign(window: nil, form_round: 0, night: Night.of(user.site_id))
    |> assign(may_make?: SuiteForm.subjects(user) != [], may_all?: may_all?(user))
    |> assign(:opens_checks?, opens_checks?(user))
    |> assign(may_change?: AccessPermissions.match?(user, %{}, permissions: @settings))
    |> assign(heard: Heard.none(), none_heard: Heard.none())
    |> Ask.attach()
    |> Windows.attach(start_over: :form_round)
    |> Leave.attach(params: [])
    |> Toast.attach()
    |> LivePage.follow(&Topics.evals/1)
  end

  defp may_all?(user), do: Scope.may?(EvalFullRun, :start, user, user.site_id)

  @impl true
  def handle_params(params, uri, socket) do
    new_socket =
      socket
      |> assign(q: Helpers.search_text(params["q"]))
      |> assign(view: Helpers.pick(params["filter"], @views, "parts"))
      |> url_state(uri)
      |> try_first(params)
      |> look_at(site_of(socket, params["site"]))

    {:noreply, new_socket}
  end

  # Only a master on All sites narrows the page to a site, and only to one there is.
  defp site_of(%{assigns: %{every_site?: true}}, site_id) when is_binary(site_id) do
    case SiteState.get(site_id) do
      {:ok, _site} -> site_id
      _gone -> nil
    end
  end

  defp site_of(_socket, _none), do: nil

  # Who the page reads as: a master who narrowed it to a site is that site's admin from here on, in
  # every read, table and window. What was read of the other sites is read again.
  defp look_at(%{assigns: %{site: site, read?: true}} = socket, site), do: socket

  defp look_at(%{assigns: %{person: person}} = socket, site) do
    reader = if site, do: Scope.on_site(person, site), else: person

    socket
    |> assign(site: site, reader: reader, read?: true, night: Night.of(reader.site_id))
    |> assign(numbers: nil, full: nil, fulls: nil, listed: @listed, drawer: nil)
    |> assign(matrix: nil, trial: nil, closed: nil, closed_trial: nil)
    |> read()
  end

  defp url_state(%{assigns: %{q: q, view: view}} = socket, uri) do
    kept = Map.reject(%{"view" => view, "q" => q}, fn {_name, value} -> is_nil(value) end)
    assign(socket, :url_state, UrlNames.decode(kept, uri, EvalSuite, @names))
  end

  # "Try it first" beside a job of the settings: its model and the job, waiting in the form.
  defp try_first(%{assigns: %{matrix: nil}} = socket, %{"try" => model} = params),
    do: assign(socket, :tries, %{model: Helpers.uuid(model), job: job(params["job"])})

  defp try_first(socket, _params), do: socket

  defp job(key) when is_binary(key) do
    case Plugins.fetch(:model_jobs, key) do
      {:ok, _module} -> key
      :error -> nil
    end
  end

  defp job(_none), do: nil

  defp go(%{assigns: %{q: q, view: view, site: site}} = socket, changes) do
    %{"filter" => view, "q" => q, "site" => site}
    |> Map.merge(changes)
    |> Enum.reject(fn {_key, value} -> value in [nil, "", "parts"] end)
    |> Enum.sort()
    |> Routes.evals_path()
    |> then(&push_patch(socket, to: &1, replace: true))
  end

  ## Reading

  defp read(%{assigns: %{reader: user}} = socket) do
    socket
    |> assign(:failed?, false)
    |> MishkaGervaz.Messages.start_async(:numbers, fn ->
      made = Provide.missing(user.site_id)
      {made, Overview.numbers(user)}
    end)
    |> MishkaGervaz.Messages.start_async(:full, full(user, socket.assigns.listed))
    |> MishkaGervaz.Messages.start_async(:models, fn -> models(user) end)
  end

  defp models(user), do: {OnModel.matrix(user), Overview.trial(user)}

  # The newest run of every suite of the reader's site, or the newest of each site on All sites.
  defp full(%{site_id: nil} = user, listed), do: fn -> {nil, Overview.fulls(user, listed)} end
  defp full(user, _listed), do: fn -> {Overview.full(user), nil} end

  @impl true
  def handle_async(:numbers, {:ok, {[], numbers}}, socket),
    do: {:noreply, assign(socket, :numbers, numbers)}

  # The first look at a site makes its suites, many at once, and the table may have been read
  # before the last of them: it is read once more, in its order. The page has heard each of them by
  # now, so what it heard asks for no third read.
  def handle_async(:numbers, {:ok, {_made, numbers}}, socket) do
    send_update(Table, id: Parts.table_id(socket.assigns.reader), gervaz_refresh: true)
    {:noreply, socket |> assign(:numbers, numbers) |> update(:heard, &%{&1 | table?: false})}
  end

  def handle_async(:numbers, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, :failed?, true)}

  def handle_async(:full, {:ok, {full, fulls}}, socket),
    do: {:noreply, assign(socket, full: full, fulls: fulls)}

  def handle_async(:full, {:exit, _reason}, socket), do: {:noreply, socket}

  def handle_async(:models, {:ok, {matrix, trial}}, socket),
    do: {:noreply, socket |> assign(matrix: matrix, trial: trial) |> tries()}

  def handle_async(:models, {:exit, _reason}, socket), do: {:noreply, socket}

  def handle_async(
        :refresh,
        {:ok, {heard, made, numbers, {full, fulls}, {matrix, trial}}},
        socket
      ) do
    table(heard, made, Parts.table_id(socket.assigns.reader))

    new_socket =
      socket
      |> assign(numbers: numbers || socket.assigns.numbers, full: full, fulls: fulls)
      |> assign(matrix: matrix || socket.assigns.matrix, trial: trial)
      |> Refresh.refreshed(&read_again/1)

    {:noreply, new_socket}
  end

  def handle_async(:refresh, {:exit, _reason}, socket),
    do: {:noreply, Refresh.refreshed(socket, &read_again/1)}

  # Opens the form a link of the settings asked for, once the suites are read.
  defp tries(
         %{assigns: %{tries: %{}, may_all?: true, matrix: %{rows: [_suite | _more]}}} = socket
       ),
       do: window(socket, :trial, @trial_window)

  defp tries(%{assigns: %{tries: %{}, may_all?: true, reader: %{site_id: nil}}} = socket),
    do: window(socket, :trial, @trial_window)

  defp tries(socket), do: socket

  defp table(%{table?: true}, _made, table),
    do: send_update(Table, id: table, gervaz_refresh: true)

  defp table(heard, made, table) do
    Table.touch(table, Enum.to_list(heard.rows))
    Table.touch(table, Enum.to_list(heard.come) ++ made, slide_in: true)
  end

  defp refresh(socket, opts \\ []), do: Refresh.refresh(socket, &read_again/1, opts)

  # What the changes heard since the last read move, read off the page's process.
  defp read_again(%{assigns: %{reader: user, heard: heard, listed: listed}}) do
    full = full(user, listed)

    fn ->
      made = if(heard.table?, do: Provide.missing(user.site_id), else: [])
      numbers = if(heard.numbers?, do: Overview.numbers(user))
      matrix = if(heard.numbers?, do: OnModel.matrix(user))
      {heard, made, numbers, full.(), {matrix, Overview.trial(user)}}
    end
  end

  ## What the person presses

  @impl true
  def handle_event("view", %{"view" => view}, socket) when view in @views,
    do: {:noreply, go(socket, %{"filter" => view})}

  # Words that were typed stay in a gervaz form when its defaults change, so the empty value is put
  # into the box (`MishkaGervaz.Form.Web.Live.put_values/2`).
  def handle_event("clear", _params, socket) do
    MishkaGervaz.Form.Web.Live.put_values("evals-search-form", %{q: nil})
    {:noreply, go(socket, %{"filter" => nil, "q" => nil})}
  end

  def handle_event("retry", _params, %{assigns: %{failed?: true}} = socket),
    do: {:noreply, read(socket)}

  def handle_event("retry", _params, socket) do
    send_update(Table, id: Parts.table_id(socket.assigns.reader), gervaz_refresh: true)
    {:noreply, socket}
  end

  def handle_event("tile", %{"tile" => tile}, %{assigns: %{numbers: %{}}} = socket),
    do: {:noreply, tile(socket, tile)}

  def handle_event("show_worse", _params, %{assigns: %{numbers: %{}}} = socket),
    do: {:noreply, tile(socket, "worse")}

  def handle_event("close_note", %{"id" => id}, socket),
    do: {:noreply, assign(socket, :closed, id)}

  def handle_event("broke", %{"id" => id}, %{assigns: %{numbers: %{broke: broke}}} = socket) do
    new_socket =
      case Enum.find(broke, &(&1.result.id == id)) do
        nil -> socket
        one -> drawer(socket, {:broke, one})
      end

    {:noreply, new_socket}
  end

  def handle_event("new_suite", _params, %{assigns: %{may_make?: true}} = socket),
    do: {:noreply, window(socket, :new, @new_window)}

  def handle_event("edit_when", _params, %{assigns: %{may_change?: true}} = socket),
    do: {:noreply, window(socket, :when, @when_window)}

  def handle_event(
        "try_model",
        _params,
        %{assigns: %{may_all?: true, matrix: %{rows: [_suite | _more]}}} = socket
      ),
      do: {:noreply, socket |> assign(:tries, nil) |> window(:trial, @trial_window)}

  # On All sites the form asks for the site, and offers its models and suites.
  def handle_event(
        "try_model",
        _params,
        %{assigns: %{may_all?: true, reader: %{site_id: nil}}} = socket
      ),
      do: {:noreply, socket |> assign(:tries, nil) |> window(:trial, @trial_window)}

  def handle_event("stop_trial", _params, %{assigns: %{trial: %{state: :running}}} = socket) do
    %{trial: %{id: id, site_id: site_id}, reader: reader} = socket.assigns
    user = Scope.on_site(reader, site_id)
    full = Ash.get!(EvalFullRun, id, actor: user, tenant: site_id)

    new_socket =
      case Scope.update(full, :stop, user) do
        {:ok, _full} ->
          Toast.push(socket, :info, gettext("The trial was stopped. Nothing was changed."))

        {:error, _error} ->
          Toast.push(socket, :warn, gettext("It could not be stopped. It may be over."))
      end

    {:noreply, refresh(new_socket, now: true)}
  end

  def handle_event(
        "use_trial",
        %{"id" => id},
        %{assigns: %{may_all?: true, trial: %{id: id, model: model} = trial}} = socket
      )
      when is_binary(model) do
    parts = tried_parts(trial, on_site(socket, trial))

    new_socket =
      case Enum.any?(parts, &is_nil(UseModel.kept(&1))) do
        true ->
          confirm = [
            title: gettext("Use {$model} where it passes?", model: model),
            body: Using.where_text(parts, model),
            tone: :info,
            confirm_label: gettext("Use it there")
          ]

          Ask.ask(socket, confirm, trial, "use_trial_yes", %{"id" => id})

        false ->
          Toast.push(socket, :info, Using.kept_text(parts))
      end

    {:noreply, new_socket}
  end

  def handle_event(
        "use_trial_yes",
        %{"id" => id},
        %{assigns: %{may_all?: true, trial: %{id: id, model: model} = trial}} = socket
      ) do
    user = on_site(socket, trial)

    done =
      for part <- tried_parts(trial, user),
          is_nil(UseModel.kept(part)),
          do: {part, Using.press(part, user)}

    new_socket =
      socket
      |> assign(:closed_trial, id)
      |> Using.told_all(done, model)
      |> refresh(now: true)

    {:noreply, new_socket}
  end

  def handle_event("close_trial", %{"id" => id}, socket),
    do: {:noreply, assign(socket, :closed_trial, id)}

  def handle_event("run_suite", %{"id" => id}, socket) do
    new_socket =
      case shown(socket, Helpers.uuid(id)) do
        nil -> socket |> Toast.push(:warn, gettext("This suite is gone.")) |> refresh(now: true)
        suite -> run_suite(socket, suite)
      end

    {:noreply, new_socket}
  end

  def handle_event("run_all", _params, %{assigns: %{full: %{state: :running}}} = socket) do
    text = gettext("Every suite is running. See the bar under the numbers.")
    {:noreply, Toast.push(socket, :info, text)}
  end

  def handle_event(
        "run_all",
        _params,
        %{assigns: %{may_all?: true, reader: %{site_id: site_id} = user}} = socket
      )
      when is_binary(site_id) do
    confirm = [
      title: gettext("Run every suite now?"),
      body: run_all_text(FullRuns.count(user, site_id), socket.assigns.full),
      tone: :info,
      confirm_label: gettext("Run them")
    ]

    {:noreply, Ask.ask(socket, confirm, user, "run_all_yes")}
  end

  def handle_event("run_all", _params, %{assigns: %{may_all?: true}} = socket),
    do: {:noreply, window(socket, :run, @run_window)}

  def handle_event(
        "run_all_yes",
        _params,
        %{assigns: %{reader: %{site_id: site_id} = user}} = socket
      )
      when is_binary(site_id) do
    new_socket =
      case Scope.create(EvalFullRun, :start, %{}, user, user.site_id) do
        {:ok, _full} -> refresh(socket, now: true)
        {:error, _error} -> not_started(socket)
      end

    {:noreply, new_socket}
  end

  def handle_event("stop_all", %{"id" => id}, socket) do
    case a_full(socket, id) do
      %{state: :running} = full -> {:noreply, stop_all?(socket, full)}
      _over -> {:noreply, refresh(socket, now: true)}
    end
  end

  def handle_event("stop_all_yes", %{"id" => id}, socket) do
    case a_full(socket, id) do
      %{} = full -> {:noreply, stopped_all(socket, full)}
      nil -> {:noreply, socket}
    end
  end

  def handle_event("show_full", %{"id" => id}, %{assigns: %{reader: user}} = socket) do
    case a_full(socket, id) do
      %{} = full -> {:noreply, drawer(socket, {:full, full, Overview.full_run(user, full.id)})}
      nil -> {:noreply, socket}
    end
  end

  def handle_event("show_fulls", _params, %{assigns: %{reader: %{site_id: nil} = user}} = socket) do
    listed = socket.assigns.listed + @listed
    {:noreply, assign(socket, listed: listed, fulls: Overview.fulls(user, listed))}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # The run of every suite `id`, of those the page shows.
  defp a_full(%{assigns: %{full: %{id: id} = full}}, id), do: full
  defp a_full(%{assigns: %{fulls: %{rows: rows}}}, id), do: Enum.find(rows, &(&1.id == id))
  defp a_full(_socket, _another), do: nil

  # The person as they work with `record`, a run or a trial of one site.
  defp on_site(%{assigns: %{reader: reader}}, %{site_id: site_id}),
    do: Scope.on_site(reader, site_id)

  defp stop_all?(socket, full) do
    confirm = [
      title: gettext("Stop the run of every suite?"),
      body:
        gettext(
          "Suites that finished keep their result. The others keep the result of their last run. This cannot be taken back."
        ),
      tone: :danger,
      confirm_label: gettext("Stop it")
    ]

    Ask.ask(socket, confirm, full, "stop_all_yes", %{"id" => full.id})
  end

  defp stopped_all(socket, full) do
    new_socket =
      case Scope.update(full, :stop, on_site(socket, full)) do
        {:ok, _full} ->
          text =
            gettext("The run was stopped at suite {$at} of {$of}.",
              at: Parts.turn(full),
              of: length(full.suite_ids)
            )

          Toast.push(socket, :ok, text)

        {:error, _error} ->
          Toast.push(socket, :warn, gettext("It could not be stopped. It may be over."))
      end

    refresh(new_socket, now: true)
  end

  defp tile(socket, "suites") do
    count = socket.assigns.numbers.views.parts

    text =
      gettext(
        ".input {$count :number}\n.match $count\none {{Showing the one suite.}}\n* {{Showing all {$count} suites.}}",
        count: count
      )

    socket |> go(%{"filter" => "parts", "q" => nil}) |> Toast.push(:info, text)
  end

  defp tile(socket, "worse") do
    %{worse: worse, views: %{failing: failing}} = socket.assigns.numbers

    text =
      gettext(
        "Showing the suites under their bar: {$failing}. The cases that got worse are listed below: {$worse}.",
        failing: failing,
        worse: worse
      )

    socket |> go(%{"filter" => "failing", "q" => nil}) |> Toast.push(:info, text)
  end

  defp tile(socket, "cases"), do: drawer(socket, :cases)
  defp tile(socket, "passing"), do: drawer(socket, :passing)

  defp tile(%{assigns: %{full: %{} = full, reader: user}} = socket, "full"),
    do: drawer(socket, {:full, full, Overview.full_run(user, full.id)})

  defp tile(%{assigns: %{fulls: %{}}} = socket, "full"), do: drawer(socket, :fulls)
  defp tile(socket, "full"), do: drawer(socket, {:full, nil, []})
  defp tile(socket, _other), do: socket

  defp drawer(socket, what),
    do: socket |> assign(:drawer, what) |> Windows.open(@drawer, :drawer)

  defp window(socket, which, id) do
    socket
    |> assign(:window, which)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(id)
  end

  defp shown(_socket, nil), do: nil

  defp shown(%{assigns: %{reader: user}}, id) do
    opts = Overview.reader(user)
    EvalSuite |> Ash.Query.for_read(:shown, %{id: id}, opts) |> Ash.read_one!(opts)
  end

  defp run_suite(socket, %{current_run: %{}}),
    do: Toast.push(socket, :info, gettext("It is running already."))

  defp run_suite(%{assigns: %{full: %{state: :running}}} = socket, %{asked_at: %DateTime{}}),
    do: Toast.push(socket, :info, gettext("Every suite is running. This one has its turn."))

  defp run_suite(socket, suite) do
    case Scope.update(suite, :ask, on_site(socket, suite)) do
      {:ok, _asked} ->
        text =
          gettext(
            ~s(.input {$count :number}\n.match $count\none {{"{$name}" started: 1 case.}}\n* {{"{$name}" started: {$count} cases.}}),
            name: suite.shown_name,
            count: suite.cases_count
          )

        socket
        |> update(:asked, &Map.put(&1, suite.id, suite.shown_name))
        |> Toast.push(:ok, text,
          navigate: Routes.eval_suite_path(suite.id),
          link_label: gettext("Follow it")
        )

      {:error, _error} ->
        not_started(socket)
    end
  end

  # The parts of a trial that can take a model; Safety is no part of its own.
  defp tried_parts(%{tried: tried, asked_for: asked}, user) do
    tried
    |> Enum.map(& &1.suite)
    |> UseModel.parts(Map.take(asked, ["model", "job"]), user)
  end

  defp not_started(socket),
    do: Toast.push(socket, :warn, gettext("It could not start. Try again."))

  # What a run of every suite does, with how long the last one took, when there is one.
  defp run_all_text(%{suites: suites, cases: cases}, last) do
    [
      gettext("{$cases} cases of {$suites} suites run on the models in use.",
        cases: cases,
        suites: suites
      ),
      Words.by_hand(),
      took_text(last),
      gettext("Nothing is published or changed by it.")
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  defp took_text(%{state: :done, ms: ms, cost: cost}) when ms > 0,
    do:
      gettext("The last run of them all took {$time} and cost {$cost}.",
        time: Words.time(ms),
        cost: Words.cost(cost)
      )

  defp took_text(_none), do: nil

  ## What the page hears

  @impl true
  # A change of another site than the one the page is narrowed to.
  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %{data: %{site_id: of}}},
        %{assigns: %{reader: %{site_id: site_id}}} = socket
      )
      when is_binary(site_id) and is_binary(of) and of != site_id,
      do: {:noreply, socket}

  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket) do
    new_socket =
      socket
      |> update(:heard, &Heard.add(&1, message))
      |> ended(message)
      |> LivePage.heard_row(message, %{}, &refresh/1)

    {:noreply, new_socket}
  end

  def handle_info(:refresh_due, socket), do: {:noreply, Refresh.due(socket, &read_again/1)}

  def handle_info({:site_picked, site}, %{assigns: %{every_site?: true}} = socket),
    do: {:noreply, go(socket, %{"site" => site})}

  def handle_info({:evals_q, text}, socket) do
    new_socket =
      case Helpers.search_text(text) == socket.assigns.q do
        true -> socket
        false -> go(socket, %{"q" => Helpers.search_text(text)})
      end

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %SuiteForm{kept: suite}}, socket) do
    new_socket =
      socket
      |> closed(@new_window)
      |> Toast.push(:ok, made_text(suite.name, cases(socket, suite)),
        navigate: Routes.eval_suite_path(suite.id),
        link_label: gettext("Open it")
      )
      |> refresh(now: true)

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %TrialForm{kept: full, model: model}}, socket) do
    text =
      gettext(
        ".input {$count :number}\n.match $count\none {{The trial on {$model} started: 1 suite.}}\n* {{The trial on {$model} started: {$count} suites.}}",
        model: model,
        count: length(full.suite_ids)
      )

    {:noreply, socket |> closed(@trial_window) |> Toast.push(:info, text) |> refresh(now: true)}
  end

  def handle_info({:form_saved, :create, %RunForm{kept: full}}, socket) do
    text =
      gettext(
        ".input {$count :number}\n.match $count\none {{1 suite runs now. See the bar under the numbers.}}\n* {{{$count} suites run now, one after the other. See the bar under the numbers.}}",
        count: length(full.suite_ids)
      )

    {:noreply, socket |> closed(@run_window) |> Toast.push(:ok, text) |> refresh(now: true)}
  end

  def handle_info({:form_saved, :create, %WhenForm{night: on?, hour: hour}}, socket) do
    text =
      case on? do
        true -> gettext("Saved. The night run starts at {$hour}.", hour: Night.clock(hour))
        false -> gettext("Saved. The night run is off: slow drift will not show by itself.")
      end

    new_socket =
      socket
      |> closed(@when_window)
      |> assign(:night, Night.of(socket.assigns.reader.site_id))
      |> Toast.push(:ok, text)

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, SuiteForm}, socket),
    do: {:noreply, closed(socket, @new_window)}

  def handle_info({:form_cancelled, TrialForm}, socket),
    do: {:noreply, closed(socket, @trial_window)}

  def handle_info({:form_cancelled, RunForm}, socket),
    do: {:noreply, closed(socket, @run_window)}

  def handle_info({:form_cancelled, WhenForm}, socket),
    do: {:noreply, closed(socket, @when_window)}

  def handle_info(_message, socket), do: {:noreply, socket}

  defp opens_checks?(user),
    do: Features.on?(:checks) and SidebarMenu.opens?(user, "automation.checks")

  defp closed(socket, window), do: socket |> Windows.close(window) |> assign(:window, nil)

  defp cases(socket, suite) do
    case shown(socket, suite.id) do
      %{cases_count: count} -> count
      nil -> 0
    end
  end

  defp made_text(name, 0),
    do: gettext("The suite \"{$name}\" was created. Add its first case.", name: name)

  defp made_text(name, count),
    do:
      gettext(
        ~s(.input {$count :number}\n.match $count\none {{The suite "{$name}" was created with 1 case. Run it once to see where it stands.}}\n* {{The suite "{$name}" was created with {$count} cases. Run it once to see where it stands.}}),
        name: name,
        count: count
      )

  # The end of a run this person started from a row.
  defp ended(%{assigns: %{asked: asked}} = socket, %{
         payload: %{resource: MishkaAutomation.EvalRun, data: %{suite_id: id, state: state} = run}
       })
       when is_map_key(asked, id) and state != :running do
    text =
      case state do
        :failed ->
          gettext("\"{$name}\" could not run.", name: asked[id])

        _over ->
          gettext("\"{$name}\" ran: {$result}.", name: asked[id], result: Words.result(run))
      end

    socket
    |> update(:asked, &Map.delete(&1, id))
    |> Toast.push(if(run.passed, do: :ok, else: :warn), text,
      navigate: Routes.eval_suite_path(id, "runs"),
      link_label: gettext("Open it")
    )
  end

  defp ended(socket, _message), do: socket

  ## The page

  @impl true
  def render(assigns) do
    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="automation-evals-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <Components.page_head
        live_held={@live_held}
        title={gettext("Evals")}
        crumbs={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          SidebarMenu.crumb(@current_user, "automation.trust"),
          %{label: gettext("Evals")}
        ]}
      >
        <:sub>
          {gettext(
            "Every part that uses a model has a set of examples with what a good answer has. They run by themselves and when you press Run, so a change that makes things worse is caught early."
          )}
        </:sub>
        <:actions>
          <.live_component
            :if={@every_site?}
            module={SitePick}
            id="evals-site"
            current_user={@person}
            chosen={@site || "all"}
            told
            testid="evals-site"
          />
          <Components.action_button
            :if={@opens_checks?}
            icon="shield"
            class="h-10!"
            navigate={Routes.checks_path()}
            data-testid="evals-checks"
          >
            {gettext("Checks and lessons")}
          </Components.action_button>
          <Components.action_button
            :if={@may_make?}
            icon="plus"
            icon_stroke="2.2"
            class="h-10!"
            phx-click="new_suite"
            data-testid="evals-new"
          >
            {gettext("New suite")}
          </Components.action_button>
          <.run_all :if={@may_all?} full={@full} numbers={@numbers} />
        </:actions>
      </Components.page_head>

      <Components.banner
        :if={@numbers && @numbers.month_used}
        tone={:warn}
        icon="clock"
        testid="evals-month-used"
      >
        {gettext(
          "The {$limit} that evals may spend in a month is used. No suite asks a model until the next month begins, and a publish is not checked. A higher limit is in Settings, under Limits.",
          limit: Words.cost(@numbers.month_used)
        )}
        <:actions>
          <Components.action_button
            navigate={Routes.settings_path("limits")}
            data-testid="evals-month-limits"
          >
            {gettext("Open the limits")}
          </Components.action_button>
        </:actions>
      </Components.banner>

      <div :if={@numbers} class="flex flex-col gap-4">
        <Parts.tiles
          numbers={@numbers}
          full={@full}
          fulls={@fulls}
          night={@night}
          user={@reader}
        />
        <Parts.strip
          :for={full <- running(@fulls)}
          numbers={@numbers}
          full={full}
          site={full.site.name}
          writer?={@may_all?}
        />
        <Parts.strip
          :if={running(@fulls) == []}
          numbers={@numbers}
          full={@full}
          closed={@closed}
          first={first(@reader)}
          writer?={@may_all?}
        />
      </div>
      <div
        :if={is_nil(@numbers) and !@failed?}
        class="flex flex-col gap-4"
        aria-busy="true"
        data-testid="evals-numbers-loading"
      >
        <div class="grid grid-cols-5 gap-3.5 max-[1100px]:grid-cols-3 max-[640px]:grid-cols-2">
          <div :for={_ <- 1..5} class="mk-skel h-[74px] rounded-2xl"></div>
        </div>
        <div class="mk-skel h-[46px] rounded-2xl"></div>
      </div>
      <Components.list_state
        :if={@failed?}
        status={:error}
        title={gettext("The numbers could not be read")}
        text={gettext("The server took too long. Nothing was changed.")}
        testid="evals-numbers-error"
      >
        <:action>
          <Components.action_button phx-click="retry" data-testid="evals-numbers-retry">
            {gettext("Try again")}
          </Components.action_button>
        </:action>
      </Components.list_state>

      <Parts.table url_state={@url_state} view={@view} q={@q} numbers={@numbers} user={@reader} />

      <div class="grid grid-cols-[minmax(0,1fr)_minmax(0,1.25fr)] items-start gap-4 max-[1100px]:grid-cols-1">
        <Parts.models
          matrix={@matrix}
          trial={@trial}
          closed={@closed_trial}
          busy?={match?(%{state: :running}, @full)}
          may?={@may_all?}
          every_site?={is_nil(@reader.site_id)}
        />
        <Parts.worse
          :if={@numbers}
          broke={@numbers.broke}
          worse={@numbers.worse}
          suites={@numbers.worse_suites}
        />
      </div>
      <div class="grid grid-cols-[minmax(0,1.25fr)_minmax(0,1fr)] items-start gap-4 max-[1100px]:grid-cols-1">
        <Parts.whens
          night={@night}
          cases={(@numbers && @numbers.cases.night) || 0}
          may_change?={@may_change?}
        />
        <Parts.developer :if={@numbers} cases={@numbers.cases} />
      </div>

      <.form_window
        :if={@window == :new}
        id="evals-new-window"
        round={@form_round}
        resource={SuiteForm}
        user={@reader}
        icon="beaker"
        title={gettext("New suite")}
        sub={gettext("A set of cases with known answers for one AI part.")}
        width="sm:w-[min(780px,calc(100vw-48px))]"
        note={
          gettext("A new suite warns only. Look at what it says a few times before you trust it.")
        }
        submit={gettext("Create the suite")}
        save="evals-new-save"
        defaults={new_defaults(@reader)}
      />
      <.form_window
        :if={@window == :run}
        id="evals-run-window"
        round={@form_round}
        resource={RunForm}
        user={@reader}
        icon="play"
        title={gettext("Run every suite")}
        sub={gettext("All the suites of one site, one after the other.")}
        width="sm:w-[min(560px,calc(100vw-48px))]"
        note={gettext("Nothing is published or changed by it.") <> " " <> Words.by_hand()}
        submit={gettext("Run them")}
        save="evals-run-save"
        defaults={%{}}
      />
      <.form_window
        :if={@window == :when}
        id="evals-when-window"
        round={@form_round}
        resource={WhenForm}
        user={@reader}
        icon="clock"
        title={gettext("When evals run")}
        sub={gettext("Which changes start them by themselves.")}
        width="sm:w-[min(660px,calc(100vw-48px))]"
        note={
          gettext(
            "Before a publish and before a new model reads the notes they always run. That cannot be turned off."
          )
        }
        submit={gettext("Save")}
        save="evals-when-save"
        defaults={
          %{
            night: @night.on?,
            hour: to_string(@night.hour),
            cap: Decimal.to_string(@night.cap, :normal),
            tell: to_string(@night.tell),
            tool: @night.on_tool?,
            plugin: @night.on_plugin?
          }
        }
      />

      <.form_window
        :if={@window == :trial}
        id="evals-trial-window"
        round={@form_round}
        resource={TrialForm}
        user={@reader}
        icon="beaker"
        title={gettext("Try a model")}
        sub={
          gettext("The same cases, on a model that is not in use. No job and no workflow changes.")
        }
        width="sm:w-[min(700px,calc(100vw-48px))]"
        note={
          gettext(
            "A switch is a separate step: \"Use it where it passes\" on the result, or \"Use it\" on the page of a suite."
          )
        }
        submit={gettext("Start the trial")}
        save="evals-trial-save"
        defaults={trial_defaults(@reader, @tries)}
      />

      <Windows.drawer
        id="evals-drawer"
        title={drawer_title(@drawer, @numbers)}
        sub={drawer_sub(@drawer, @numbers)}
        icon="hero-beaker"
      >
        <Parts.cases_drawer :if={@drawer == :cases} cases={@numbers.cases} />
        <Parts.suites_drawer :if={@drawer == :passing} runs={@numbers.runs} />
        <Parts.fulls_drawer :if={@drawer == :fulls and @fulls} fulls={@fulls} writer?={@may_all?} />
        <Parts.full_drawer
          :if={match?({:full, _, _}, @drawer)}
          full={elem(@drawer, 1)}
          runs={elem(@drawer, 2)}
          night={Night.of(elem(@drawer, 1) && elem(@drawer, 1).site_id)}
        />
        <Parts.broke_drawer :if={match?({:broke, _}, @drawer)} one={elem(@drawer, 1)} />
      </Windows.drawer>

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  # Where the first example is written: the suite of the first part that takes them by hand.
  defp first(%{site_id: nil}), do: nil

  defp first(user) do
    case SuiteForm.subjects(user) do
      [subject | _more] -> Routes.eval_suite_path(to_string(Plugins.values(subject).part))
      [] -> nil
    end
  end

  # A site admin's own site, or the one a master picked; on All sites the form asks for it.
  defp new_defaults(user) do
    subject = user |> SuiteForm.subjects() |> hd() |> Plugins.key()

    %{
      site_id: user.site_id,
      subject: subject,
      things: SuiteForm.things(user),
      from: "empty",
      bar: "95",
      runs_on: "always"
    }
  end

  # The suites and the models are a site's, so on All sites the form reads those of the site picked in it.
  defp trial_defaults(%{site_id: nil}, tries),
    do: %{job: tries && tries.job, share: "all", cap: "2"}

  defp trial_defaults(user, tries) do
    models = OnModel.models(user.site_id)
    offered = TrialForm.offered(user)

    %{
      site_id: user.site_id,
      models: models,
      offered: offered,
      model: tries && Enum.find_value(models, fn {name, id} -> id == tries.model && name end),
      job: tries && tries.job,
      share: "all",
      suites: Enum.map(offered, &elem(&1, 1)),
      cap: "2"
    }
  end

  # The runs of every suite that go on now, of the sites the page lists; each has its bar.
  defp running(%{rows: rows}), do: Enum.filter(rows, &(&1.state == :running))
  defp running(_one_site), do: []

  attr(:full, :map, default: nil)
  attr(:numbers, :map, default: nil)

  defp run_all(%{full: %{state: :running} = full} = assigns) do
    of = length(full.suite_ids)
    assigns = assign(assigns, at: Parts.turn(full), of: of)

    ~H"""
    <Components.action_button
      variant={:primary}
      icon="loop"
      phx-click="run_all"
      data-testid="evals-run-all"
    >
      {gettext("Running {$at} of {$of}", at: @at, of: @of)}
    </Components.action_button>
    """
  end

  defp run_all(assigns) do
    assigns = assign(assigns, :cannot, cannot_all(assigns))

    ~H"""
    <span title={@cannot || Words.by_hand()}>
      <Components.action_button
        variant={:primary}
        icon="play"
        phx-click="run_all"
        disabled={is_nil(@numbers) or is_binary(@cannot)}
        data-testid="evals-run-all"
      >
        {gettext("Run every suite")}
      </Components.action_button>
    </span>
    """
  end

  defp cannot_all(%{numbers: %{cases: %{all: 0}}}), do: gettext("No suite has a case to run")
  defp cannot_all(_ready), do: nil

  defp drawer_title(:cases, _numbers), do: gettext("Where the cases come from")

  defp drawer_title(:passing, numbers),
    do:
      gettext("Passing: {$share}",
        share: Words.floored(numbers.passing, numbers.counted) || gettext("n/a")
      )

  defp drawer_title(:fulls, _numbers), do: gettext("The last full run of each site")
  defp drawer_title({:full, _full, _runs}, _numbers), do: gettext("The last full run")
  defp drawer_title({:broke, one}, _numbers), do: one.result.name
  defp drawer_title(_none, _numbers), do: ""

  defp drawer_sub(:cases, numbers),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 case with a known answer}}\n* {{{$count} cases with a known answer}}",
        count: numbers.cases.all
      )

  defp drawer_sub(:passing, numbers),
    do:
      gettext("{$passing} of {$counted} cases, on the models in use",
        passing: numbers.passing,
        counted: numbers.counted
      )

  defp drawer_sub(:fulls, _numbers), do: gettext("The newest first")
  defp drawer_sub({:full, %{site: %{name: name}}, _runs}, _numbers), do: name
  defp drawer_sub({:full, %{} = full, _runs}, _numbers), do: Evals.why("", full.why)

  defp drawer_sub({:broke, one}, _numbers),
    do: gettext("Got worse in {$suite}", suite: one.suite.shown_name)

  defp drawer_sub(_none, _numbers), do: ""

  attr(:id, :string, required: true)
  attr(:round, :integer, required: true)
  attr(:resource, :atom, required: true)
  attr(:user, :map, required: true)
  attr(:icon, :string, required: true)
  attr(:title, :string, required: true)
  attr(:sub, :string, required: true)
  attr(:note, :string, required: true)
  attr(:submit, :string, required: true)
  attr(:save, :string, required: true)
  attr(:width, :string, required: true)
  attr(:defaults, :map, required: true)

  defp form_window(assigns) do
    assigns = assign(assigns, :form_id, "#{assigns.id}-form-#{assigns.round}")

    ~H"""
    <UIAdapter.window
      id={@id}
      icon={@icon}
      title={@title}
      sub={@sub}
      request_close={Windows.ask_close(@id)}
      class={@width}
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={@defaults}
      />
      <:footer>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">{@note}</span>
        <Components.action_button phx-click={Windows.ask_close(@id)}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          phx-disable-with={gettext("Saving…")}
          data-testid={@save}
        >
          {@submit}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
