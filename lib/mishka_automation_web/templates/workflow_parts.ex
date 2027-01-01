# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.WorkflowParts do
  @moduledoc """
  What a workflow row of the Workflows page (#28) shows, read from the row the list loaded
  (`MishkaAutomation.Workflow.Page.Lanes.loads/0`), shared by the Lanes and the Board
  (`MishkaAutomationWeb.Templates.WorkflowLanes`, `MishkaAutomationWeb.Templates.WorkflowBoard`)
  and the page: the step segments of its newest run, the line under them, its last 20 results,
  its owner, and who may do what with it. It reads nothing of its own.

  It also holds what the table and the "New workflow" form declare as functions: the options of
  the form's selects, and `picked/3`, the handler of every bulk action, which hands the page the
  workflows a selection names.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.Component, only: [sigil_H: 2, assign: 2, link: 1]

  alias MishkaAutomation.{ModelJob, Scope}
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Workflow.Page.Lanes
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomation.Workflow.Unreadable
  alias MishkaAutomationWeb.{Design, FormState, Live, Needs, Pickers, Routes}
  alias MishkaAutomationWeb.Run.{Costs, Words}
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Picked
  alias MishkaGervaz.Table.Web.DataLoader
  alias MishkaGervaz.Table.Web.Live, as: Table

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  ## The "New workflow" form

  @doc """
  The line under the "New workflow" form's template search and its cards: a link to the
  Templates page, where every template is, a page at a time, with its groups and its preview.
  """
  @spec every_template(map()) :: Phoenix.LiveView.Rendered.t()
  def every_template(assigns) do
    ~H"""
    <p
      class="mt-4 mb-0 text-[12.5px] font-medium text-[#6f6d68]"
      data-testid="new-workflow-every-template"
    >
      {gettext("Not here?")}
      <.link
        navigate={MishkaAutomationWeb.Routes.templates_path()}
        class="font-semibold text-[#5b57d6] hover:underline"
      >
        {gettext("See every template")}
      </.link>
    </p>
    """
  end

  ## Who may do what

  @doc """
  Whether `user` holds at least `role` in the project of `workflow`: a master and a person
  holding all of Automation always do, anyone else by the role the row read for them
  (`actor_role`). It runs no query.
  """
  @spec may?(map(), map() | nil, atom()) :: boolean()
  def may?(_workflow, nil, _role), do: false

  def may?(workflow, user, role) do
    AdminSite.master?(user) or AccessPermissions.match?(user, %{}, permissions: @all) or
      Map.get(workflow, :actor_role) in ProjectRole.at_least(role, Map.get(workflow, :site_id))
  end

  ## A bulk action's rows

  @doc """
  The handler of every bulk action of the table: reads the workflows `selected` names through the
  table's own read and sends them to the page as `{:workflows_picked, kind, workflows}`. The page
  asks, acts and empties the selection.
  """
  @spec picked(atom(), term(), map()) :: :ok | {:error, term()}
  def picked(kind, selected, state) do
    case Picked.records(selected, state, load: [:shown_state, :run_count]) do
      {:ok, workflows} ->
        send(self(), {:workflows_picked, kind, workflows})
        :ok

      {:error, error} ->
        {:error, error}
    end
  end

  @doc """
  Whether the bulk action `kind` can change a row of the open view: none of these an archived one,
  under the chip Paused or Draft nothing runs and nothing is paused, and only a paused workflow is
  turned on.
  """
  @spec fits_view?(:run_now | :pause | :resume, map()) :: boolean()
  def fits_view?(_kind, %{archive_status: :archived}), do: false

  def fits_view?(kind, %{filter_values: %{state: chip}}) when chip in ["paused", "draft"],
    do: kind == :resume and chip == "paused"

  def fits_view?(kind, %{filter_values: %{state: "" <> chip}}) when chip != "",
    do: kind != :resume

  def fits_view?(_kind, _every_state), do: true

  ## The view

  @doc """
  The table's `on_template_switch` hook: hands the template the switcher asks for to the page as
  `{:view_picked, name}`, which writes it into the address (`view=lanes` or `view=board`), and skips
  the table's own switch, so the table reads once, from the address, and a filter, a search or a
  reload keeps the view.
  """
  @spec view_picked(atom(), Phoenix.LiveView.Socket.t()) :: {:halt, Phoenix.LiveView.Socket.t()}
  def view_picked(name, socket) do
    send(self(), {:view_picked, name})
    {:halt, socket}
  end

  ## The order

  @doc "The order the table's rows are in (`MishkaAutomation.Workflow.Page.Lanes.sort/1`)."
  @spec order(map()) :: Lanes.order()
  def order(%{sort_fields: fields}), do: Lanes.sorted_by(fields)

  @doc """
  The time a row says: when it was last changed where the rows are sorted by that, else when it was
  made.
  """
  @spec time(map(), map()) :: String.t()
  def time(workflow, state) do
    case order(state) do
      {:changed, _direction} -> gettext("changed {$when}", when: ago(workflow.updated_at))
      _other -> gettext("created {$when}", when: ago(workflow.inserted_at))
    end
  end

  @doc """
  The table's `on_realtime` hook: keeps the lanes in their order while workflows are made and changed
  elsewhere. A new row goes to its place, on top only where the newest come first, and a changed one
  moves where the order is by its name or its last change; the table reads its rows once for it, as
  for any change it hears. A run that moves on moves no row.

  Past the first page the rows stay as they are (`MishkaAutomationWeb.Live.on_realtime/2`), and a new
  one that "Go to the top" may not show is only counted in the total. The Board and the archived ones
  follow as before.
  """
  @spec on_realtime(Ash.Notifier.Notification.t(), Phoenix.LiveView.Socket.t()) ::
          {:halt | :cont, Phoenix.LiveView.Socket.t()}
  def on_realtime(%{action: %{type: type}, data: workflow} = notification, socket) do
    state = socket.assigns.table_state

    cond do
      not lanes?(state) or not placed?(type, order(state)) ->
        Live.on_realtime(notification, socket)

      state.page == 1 and is_nil(workflow.archived_at) ->
        Table.reorder(socket.assigns.id, workflow)
        {:cont, socket}

      type == :create ->
        {:halt, DataLoader.refresh_total(socket)}

      true ->
        Live.on_realtime(notification, socket)
    end
  end

  # Whether a workflow made or changed may belong elsewhere than on top, or than where it stands.
  defp placed?(:create, {by, :desc}) when by in [:created, :changed], do: false
  defp placed?(:create, _order), do: true
  defp placed?(:update, {by, _direction}), do: by in [:changed, :name]
  defp placed?(_destroy, _order), do: false

  defp lanes?(%{template: template, archive_status: view}),
    do: template.name() == :workflow_lanes and view == :active

  ## A row

  @doc "Whether the draft of a live `workflow` has changes that are not published (`unpublished`)."
  @spec unpublished?(map()) :: boolean()
  def unpublished?(%{live_version_id: live, unpublished: true, state: state}),
    do: live != nil and state != :archived

  def unpublished?(_workflow), do: false

  @doc """
  Why a button that starts or changes `workflow` rests: it is archived. Nil when it is not. The
  actions behind such buttons refuse it themselves.
  """
  @spec rests(map()) :: String.t() | nil
  def rests(%{state: :archived}),
    do: gettext("It is archived, so nothing here starts or changes it. Restore it first.")

  def rests(_workflow), do: nil

  @doc "The words of `unpublished?/1`, on the list, the board and the workflow's page."
  @spec unpublished_words() :: String.t()
  def unpublished_words, do: gettext("Changes not published")

  @doc "The look of `unpublished_words/0`."
  @spec unpublished_class() :: String.t()
  def unpublished_class, do: "border-[#f2dfb3] bg-[#fdf3dc] text-[#8a5a00]"

  @doc "The design's entry of the shown state of `workflow` (`MishkaAutomationWeb.Design`)."
  @spec state(map()) :: Design.entry()
  def state(%{shown_state: state}) when state in [:archived, nil],
    do: Design.workflow_state(:paused)

  def state(%{shown_state: state} = workflow) do
    Needs.look(workflow) ||
      Design.workflow_state(if never_ran?(workflow), do: :never_ran, else: state)
  end

  @doc """
  Whether a live `workflow` has no run yet, so nothing says that it is healthy. One that runs in memory keeps
  no run of its own, so it is never said of it.
  """
  @spec never_ran?(map()) :: boolean()
  def never_ran?(%{live_mode: :memory}), do: false
  def never_ran?(%{shown_state: :healthy, latest_run: nil}), do: true
  def never_ran?(_workflow), do: false

  @doc "Whether the workflow moves now: a run is going, or one waits for a person."
  @spec moving?(map()) :: boolean()
  def moving?(%{shown_state: state}), do: state in [:running, :waiting]

  @doc """
  The segments of the newest run, one per step: `:done`, then the step it is at (`:run`, `:wait`
  or `:fail`), then `:todo`. A paused workflow and a draft show every step `:todo`.
  """
  @spec segments(map()) :: [atom()]
  def segments(%{shown_state: state} = workflow) when state in [:paused, :draft, :archived],
    do: List.duplicate(:todo, steps(workflow))

  def segments(%{latest_run: %{steps_total: total, steps_done: done} = run} = workflow)
      when is_integer(total) and total > 0 do
    current = current(workflow.shown_state, run.state)
    done = min(done, (current == :todo && total) || total - 1)

    for index <- 0..(total - 1) do
      cond do
        index < done -> :done
        index == done -> current
        true -> :todo
      end
    end
  end

  def segments(workflow), do: List.duplicate(:todo, steps(workflow))

  defp current(:running, _state), do: :run
  defp current(:waiting, _state), do: :wait
  defp current(:failing, _state), do: :fail
  defp current(_healthy, _state), do: :todo

  defp steps(%{step_count: count}) when is_integer(count) and count > 0, do: count
  defp steps(_workflow), do: 1

  @doc """
  The line under the segments (#28): where the newest run is, how it ended, or why nothing runs.
  `viewer` is the person reading, so their own pause reads "Paused by you".
  """
  @spec latest_line(map(), map() | nil, DateTime.t()) :: String.t()
  def latest_line(workflow, viewer, now \\ DateTime.utc_now())

  def latest_line(%{state: :active, unreadable_since: %DateTime{}} = workflow, _viewer, _now) do
    %{title: title, text: why} = Unreadable.said(workflow)
    "#{title}. #{why}"
  end

  def latest_line(%{shown_state: :draft, latest_run: nil}, _viewer, _now),
    do: gettext("Never published")

  def latest_line(%{shown_state: :archived}, _viewer, _now),
    do: gettext("Nothing starts it while it is archived.")

  def latest_line(%{shown_state: :paused} = workflow, viewer, now) do
    who = person(workflow.paused_by_id, viewer, paused_by(workflow))
    gettext("Paused by {$who} {$when}", who: who, when: ago(workflow.paused_at, now))
  end

  def latest_line(
        %{shown_state: :running, needs_text: what, latest_run: %{state: state} = run},
        _viewer,
        _now
      )
      when is_binary(what) and state in [:held, :waiting],
      do: waits_for_need(run)

  def latest_line(%{shown_state: :running, latest_run: %{state: :held}}, _viewer, _now),
    do: gettext("Its newest run waits its turn")

  def latest_line(%{shown_state: :running, latest_run: run}, _viewer, _now),
    do: gettext("Running \"{$step}\"", step: step_name(run))

  def latest_line(%{shown_state: :waiting, latest_run: run}, _viewer, _now),
    do: gettext("Waiting for you at \"{$step}\"", step: step_name(run))

  def latest_line(
        %{shown_state: :failing, skipping_name: name, latest_run: %{state: state}},
        _viewer,
        _now
      )
      when is_binary(name) and state != :failed,
      do: gettext("The connection \"{$name}\" is refused", name: name)

  def latest_line(%{shown_state: :failing, latest_run: run} = workflow, _viewer, now),
    do:
      gettext("Failed at \"{$step}\" · {$time}",
        step: step_name(run),
        time: Words.clock(run.finished_at || run.updated_at, now, RunList.zone(workflow.site_id))
      )

  def latest_line(%{shown_state: :draft, latest_run: run}, _viewer, now),
    do: gettext("Tried in the sandbox {$when}", when: ago(run.inserted_at, now))

  def latest_line(%{latest_run: nil, paused_at: %DateTime{}}, _viewer, _now),
    do: gettext("On again. It waits for its next run.")

  def latest_line(%{latest_run: nil}, _viewer, _now),
    do: gettext("Published. It waits for its first run.")

  def latest_line(%{latest_run: run, paused_at: %DateTime{} = paused}, _viewer, _now)
      when not is_nil(run) do
    case DateTime.compare(run.inserted_at, paused) do
      :lt -> gettext("On again. It waits for its next run.")
      _later -> finished(run)
    end
  end

  # A run a person stopped, or a refused card, is said also after more runs of the day.
  def latest_line(%{latest_run: %{state: :cancelled} = run}, _viewer, _now), do: finished(run)

  def latest_line(%{runs_today: today}, _viewer, _now) when is_integer(today) and today > 1,
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} run today}}\n* {{{$count} runs today}}",
        count: today
      )

  def latest_line(%{latest_run: run}, _viewer, _now), do: finished(run)

  # What it waits for is said on the line under this one (`waiting_line/1`).
  defp waits_for_need(%{state: :held, held_for: :needs}), do: gettext("Its newest start waits")
  defp waits_for_need(%{state: :held}), do: gettext("Its newest run waits its turn")
  defp waits_for_need(run), do: gettext("Waits at \"{$step}\"", step: step_name(run))

  defp finished(%{state: :cancelled} = run),
    do: gettext("Stopped {$when}", when: ago(run.finished_at || run.updated_at))

  defp finished(run),
    do: gettext("Finished {$when}", when: ago(run.finished_at || run.updated_at))

  @doc """
  The one line of a workflow where no second one is drawn (the Overview's lanes): what it waits for
  that is off (`MishkaAutomationWeb.Needs.line/1`), else `latest_line/3`.
  """
  @spec now_line(map(), map() | nil) :: String.t()
  def now_line(workflow, viewer),
    do: Needs.line(workflow) || latest_line(workflow, viewer)

  @doc """
  The line a row adds while starts of its triggers wait or are turned away, or some waited too long
  today (`MishkaAutomationWeb.Triggers.Words.waiting/1`); nil on a quiet day.
  """
  @spec waiting_line(map()) :: String.t() | nil
  def waiting_line(workflow) do
    case MishkaAutomationWeb.Triggers.Words.waiting(workflow) do
      [] -> nil
      sentences -> Enum.join(sentences, " ")
    end
  end

  @doc ~s(The step a run is at, by its name, else its id, else "its first step" for a run not started.)
  @spec step_name(map() | nil) :: String.t()
  def step_name(%{current_step_name: name}) when is_binary(name), do: name
  def step_name(%{current_step_id: id}) when is_binary(id), do: id
  def step_name(_run), do: gettext("its first step")

  @doc "The text colour of the line under the segments, by the shown state."
  @spec line_class(map()) :: String.t()
  def line_class(%{shown_state: :failing}), do: "text-[#a23a52]"
  def line_class(%{shown_state: :waiting}), do: "text-[#8a5a00]"
  def line_class(%{shown_state: :running}), do: "text-[#4f4bcc]"

  def line_class(%{shown_state: :healthy, latest_run: %{state: :cancelled}}),
    do: "text-[#6f6d68]"

  def line_class(%{shown_state: :healthy}), do: "text-[#177a53]"
  def line_class(_quiet), do: "text-[#6f6d68]"

  @doc """
  The last 20 results, oldest first, and grey squares after them up to 20: `:ok`, `:asked` (it
  finished after asking a person), `:warned` (with a warning), `:fail`, `:run` and `:none`.
  """
  @spec history(map()) :: [atom()]
  def history(%{recent_runs: runs}) when is_list(runs) do
    results = runs |> Enum.reverse() |> Enum.map(&result/1)
    results ++ List.duplicate(:none, 20 - length(results))
  end

  def history(_workflow), do: List.duplicate(:none, 20)

  defp result(%{state: :succeeded, warned: true}), do: :warned
  defp result(%{state: :succeeded, asked: true}), do: :asked
  defp result(%{state: :succeeded}), do: :ok
  defp result(%{state: :failed}), do: :fail
  defp result(%{state: state}) when state in [:held, :queued, :running], do: :run
  defp result(%{state: :waiting}), do: :asked
  defp result(_cancelled), do: :none

  @doc ~s(The share of runs that finished well, "96%", or "n/a" when none finished yet.)
  @spec well(map()) :: String.t()
  def well(%{well_share: share}) when is_float(share), do: percent(share)
  def well(_workflow), do: gettext("n/a")

  @doc """
  What one run of the workflow costs: the average of its last 20 finished runs outside the sandbox
  (`run_costs`, `MishkaAutomationWeb.Run.Costs.a_run/1`), or "n/a" before one finished, as
  `well/1`.
  """
  @spec cost(map()) :: String.t()
  def cost(workflow), do: workflow |> Map.get(:run_costs) |> Costs.a_run()

  @doc "What `cost/1` says on hover when some calls have no known price, else nil."
  @spec cost_title(map()) :: String.t() | nil
  def cost_title(workflow), do: workflow |> Map.get(:run_costs) |> Costs.a_run_title()

  @doc ~s(A share of one as the pages write it, to one digit after the comma: "98.9%", "100%".)
  @spec percent(float()) :: String.t()
  def percent(share),
    do:
      Localized.number(share,
        format: :percent,
        max_fractional_digits: 1,
        rounding_mode: :half_up
      )

  @doc "How it starts and its steps: \"On a schedule · 0 2 * * * · 4 steps\", with `starts/1`."
  @spec where(map()) :: String.t()
  def where(workflow) do
    steps =
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} step}}\n* {{{$count} steps}}",
        count: workflow.step_count || 0
      )

    starts(workflow) <> " · " <> steps
  end

  @doc """
  How it starts: its main trigger, and when it has more starts (`start_count`) how many more,
  \"On a schedule · 0 2 * * * +1 start\".
  """
  @spec starts(map()) :: String.t()
  def starts(%{start_count: count} = workflow) when is_integer(count) and count > 1,
    do:
      Design.trigger_text(workflow.trigger) <>
        " " <>
        gettext(
          ".input {$count :number}\n.match $count\none {{+1 start}}\n* {{+{$count} starts}}",
          count: count - 1
        )

  def starts(workflow), do: Design.trigger_text(workflow.trigger)

  ## People

  @doc """
  The owner's whole name as the row can read it: its `owner_text` when loaded (a master's
  included, `MishkaAutomation.People`), else the name of their address, or "someone".
  """
  @spec owner_name(map()) :: String.t()
  def owner_name(%{owner_text: text}) when is_binary(text), do: text
  def owner_name(workflow), do: person_name(Map.get(workflow, :owner))

  @doc ~s(The owner's first name, "Owen" for "Owen Ward".)
  @spec owner_short(map()) :: String.t()
  def owner_short(workflow), do: workflow |> owner_name() |> String.split(" ") |> hd()

  @doc "The avatar colours of a name: the design's six pairs, picked by the name."
  @spec avatar_class(String.t()) :: String.t()
  def avatar_class(name) do
    Enum.at(
      [
        "bg-[#eeedfb] text-[#4f4bcc]",
        "bg-[#e9f6ef] text-[#177a53]",
        "bg-[#fbf0e3] text-[#8a5a00]",
        "bg-[#eef1fb] text-[#3d55b8]",
        "bg-[#fbeef1] text-[#a23a52]",
        "bg-[#f2f1ec] text-[#5c5a54]"
      ],
      :erlang.phash2(name, 6)
    )
  end

  defp person(nil, _viewer, _person), do: gettext("someone")
  defp person(id, %{id: id}, _person), do: gettext("you")
  defp person(_id, _viewer, name) when is_binary(name), do: name
  defp person(_id, _viewer, person), do: person_name(person)

  defp paused_by(%{paused_by_text: name}) when is_binary(name), do: name
  defp paused_by(workflow), do: Map.get(workflow, :paused_by)

  @doc ~s(Who archived `workflow`, as `viewer` may see them: "you" for themselves, "someone" for nobody known.)
  @spec archived_by(map(), map() | nil) :: String.t()
  def archived_by(workflow, viewer) do
    name = Map.get(workflow, :archived_by_text) || Map.get(workflow, :archived_by)
    person(workflow.archived_by_id, viewer, name)
  end

  @doc """
  Who published `version`: its `published_by_text` when loaded (a master's included,
  `MishkaAutomation.People`), else the name of the loaded `published_by`, or "someone".
  """
  @spec published_by_name(map()) :: String.t()
  def published_by_name(%{published_by_text: text}) when is_binary(text), do: text
  def published_by_name(version), do: person_name(Map.get(version, :published_by))

  @doc ~s[A person's name as the row can read it (`MishkaAutomation.People.display/1`), or "someone" when it may not.]
  @spec person_name(map() | nil) :: String.t()
  def person_name(%{email: email} = person) when not is_nil(email),
    do: MishkaAutomation.People.display(person)

  def person_name(_person), do: gettext("someone")

  ## Time

  @doc """
  How long ago `at` was: "just now" within a minute (or for no time), "5 min. ago", "3 hr. ago",
  "yesterday" and "3 days ago" within a week, "on Jul 3" before that.
  """
  @spec ago(DateTime.t() | nil, DateTime.t()) :: String.t()
  def ago(at, now \\ DateTime.utc_now())
  def ago(nil, _now), do: gettext("just now")

  def ago(at, now) do
    case DateTime.diff(now, at) do
      seconds when seconds < 60 -> gettext("just now")
      seconds when seconds < 3600 -> since(now, seconds - rem(seconds, 60))
      seconds when seconds < 86_400 -> since(now, seconds - rem(seconds, 3600))
      seconds when seconds < 604_800 -> short_ago(SiteClock.local(at), now)
      _older -> gettext("on {$day}", day: Localized.date(at, :MMMd))
    end
  end

  # Localize counts the hours a clock struck between the two, so 61 minutes may read "2 hr. ago": it is
  # given whole minutes and hours.
  defp since(now, seconds), do: now |> DateTime.add(-seconds) |> short_ago(now)

  defp short_ago(at, now), do: Localized.ago(at, relative_to: now, format: :short)

  ## The form's choices

  @doc """
  How a new workflow may start, as cards. "Describe it" is there when something on the site the form
  works in drafts from a person's words (`MishkaAutomation.Drafter`; the page's `defaults`, `drafter`).
  """
  @spec start_options(map()) :: [keyword()]
  def start_options(state) do
    [
      [
        label: gettext("From a template"),
        value: "template",
        description: gettext("A ready workflow, made in one click.")
      ],
      [
        label: gettext("Start empty"),
        value: "empty",
        description: gettext("An empty canvas with one trigger.")
      ]
    ] ++ describe(state.defaults[:drafter])
  end

  defp describe(none) when none in [nil, :none], do: []

  defp describe(_there) do
    [
      [
        label: gettext("Describe it"),
        value: "describe",
        description:
          gettext("Write what you want. The assistant drafts the steps, and you review them.")
      ]
    ]
  end

  @doc "Whether \"Describe it\" is picked where nobody can draft now, such as a site with no model."
  @spec nobody_drafts?(map()) :: boolean()
  def nobody_drafts?(state) do
    FormState.value(state, :start_with, "template") == "describe" and
      match?({:error, _why}, state.defaults[:drafter])
  end

  @doc "Why nobody can draft on the site, and the way on for who may set a model."
  def nobody_drafts(%{state: %{defaults: %{drafter: {:error, why}} = defaults} = state} = assigns) do
    assigns =
      assign(assigns,
        why: why,
        may_set?: Scope.may?(ModelJob, :set, state.current_user, defaults[:site_id])
      )

    ~H"""
    <p
      class="mt-4 mb-0 text-[12.5px] font-medium text-[#8a5a12]"
      data-testid="new-workflow-nobody-drafts"
    >
      {@why}
      <.link
        :if={@may_set?}
        navigate={Routes.settings_path("models")}
        class="font-semibold text-[#5b57d6] hover:underline"
      >
        {gettext("Set a model for the assistant")}
      </.link>
      <span :if={not @may_set?}>
        {gettext("Ask someone who may change Automation's settings.")}
      </span>
    </p>
    """
  end

  @doc """
  Whether the form picks one of the site's projects: the page's `defaults` say the site the form
  works in has one (`has_project`). False on a site with no project, where it names a new one
  (`new_project?/1`) or says why it cannot, and while a master has not picked a site.
  """
  @spec picks_project?(map()) :: boolean()
  def picks_project?(state), do: Pickers.ready?(state) and state.defaults[:has_project] == true

  @doc """
  Whether the form names a new project for the workflow: the site has none, and the person may
  make one (the page's `defaults`, `may_make_project`).
  """
  @spec new_project?(map()) :: boolean()
  def new_project?(state),
    do: no_project_yet?(state) and state.defaults[:may_make_project] == true

  @doc "Whether the form has neither a project to pick nor the right to make one."
  @spec no_project?(map()) :: boolean()
  def no_project?(state), do: no_project_yet?(state) and state.defaults[:may_make_project] != true

  defp no_project_yet?(state), do: Pickers.ready?(state) and state.defaults[:has_project] == false

  @doc """
  The ways a new workflow starts, as cards: the installed trigger types
  (`MishkaAutomationWeb.Triggers.Words.kinds/0`, never a stand-in for one no plugin adds), each
  with one line on what starts it.
  """
  @spec trigger_options() :: [keyword()]
  def trigger_options do
    for kind <- MishkaAutomationWeb.Triggers.Words.kinds() do
      [label: kind.label, value: kind.key, description: trigger_text(kind)]
    end
  end

  defp trigger_text(%{key: "manual"}), do: gettext("Someone presses Run now.")
  defp trigger_text(%{key: "schedule"}), do: gettext("Every hour, every night, or a cron line.")
  defp trigger_text(%{key: "event"}), do: gettext("A post is published, an order is paid.")

  defp trigger_text(%{key: "webhook"}),
    do: gettext("Another service calls an address of this site.")

  defp trigger_text(%{key: "signal"}), do: gettext("Another workflow or an extension sends one.")
  defp trigger_text(%{summary: summary}), do: summary

  @doc "Whether the \"New workflow\" form of `state` starts it on a schedule, as often as one of `often`."
  @spec scheduled?(map(), [String.t()]) :: boolean()
  def scheduled?(state, often),
    do:
      FormState.value(state, :trigger_type, "manual") == "schedule" and
        FormState.value(state, :how_often, "day") in often

  @doc "How often a scheduled workflow starts."
  @spec how_often_options() :: [{String.t(), String.t()}]
  def how_often_options do
    [
      {gettext("Every 15 minutes"), "15m"},
      {gettext("Every hour"), "hour"},
      {gettext("Every day"), "day"},
      {gettext("Every week"), "week"},
      {gettext("A cron line"), "cron"}
    ]
  end

  @doc "How a webhook's call is checked."
  @spec verify_options() :: [{String.t(), String.t()}]
  def verify_options do
    [
      {gettext("A signature in a header (recommended)"), "hmac_sha256"},
      {gettext("Nothing: anyone with the address can start it"), "none"}
    ]
  end

  @doc """
  The four levels as cards: a new workflow may start at 1 or 2, and 3 and 4 are shown closed, with
  what opens them on the site the form works in (`opens/2`), since a workflow earns them with runs
  that finish well. Each says its rule and the level at work, a line each.
  """
  @spec new_level_options(map()) :: [keyword()]
  def new_level_options(state) do
    rule = state |> Pickers.site_id() |> Trust.rule()

    for level <- Design.levels() do
      %{label: label, rule: says, example: example} = Design.level(level)

      [
        label: label,
        value: to_string(level),
        description: Enum.join([says | opens(level, rule)] ++ [example], "\n"),
        disabled: level > 2
      ]
    end
  end

  @doc """
  What opens a level that is shown closed, under the site's `rule`
  (`MishkaAutomation.Workflow.Trust.rule/1`), as a list of one sentence; none for levels 1 and 2.
  """
  @spec opens(1..4, map()) :: [String.t()]
  def opens(3, %{runs: runs, in_a_row: row}),
    do: [
      gettext(
        ".input {$row :number}\n.match $row\none {{Opens after {$runs} runs at level 2, the last one good. Then a person says yes.}}\n* {{Opens after {$runs} runs at level 2, the last {$row} all good. Then a person says yes.}}",
        runs: runs,
        row: row
      )
    ]

  def opens(4, %{runs: runs, in_a_row: row}),
    do: [
      gettext(
        ".input {$row :number}\n.match $row\none {{Level 3 comes first. Then {$runs} more runs at level 3, the last one good, and a person says yes.}}\n* {{Level 3 comes first. Then {$runs} more runs at level 3, the last {$row} all good, and a person says yes.}}",
        runs: runs,
        row: row
      )
    ]

  def opens(_open, _rule), do: []

  @doc "The line under the level cards of a new workflow: when it may ask for more on the form's site."
  @spec new_level_note(map()) :: String.t()
  def new_level_note(state) do
    rule = state |> Pickers.site_id() |> Trust.rule()

    asks =
      gettext(
        ".input {$row :number}\n.match $row\none {{A new workflow starts at level 1 or 2. It can ask for the next level after {$runs} runs at its level, the last one good.}}\n* {{A new workflow starts at level 1 or 2. It can ask for the next level after {$runs} runs at its level, the last {$row} in a row good.}}",
        runs: rule.runs,
        row: rule.in_a_row
      )

    asks <> " " <> days_words(rule)
  end

  @doc """
  What `rule` (`MishkaAutomation.Workflow.Trust.rule_of/1`) asks beside the number of runs before a workflow may
  ask for the next level: the days they spread over, and the days without a failed one.
  """
  @spec days_words(map()) :: String.t()
  def days_words(rule),
    do:
      gettext(
        "The runs must spread over at least {$spread}, and none may have failed in the last {$days}.",
        spread: days(rule.spread_days),
        days: days(rule.days)
      )

  defp days(n), do: MishkaAutomationWeb.Workflow.Tabs.Settings.duration(n * 86_400)

  @doc "The help beside the level cards and on a workflow's Trust tab: what a good run is, and who says yes."
  @spec level_help() :: %{title: String.t(), text: String.t()}
  def level_help,
    do: %{
      title: gettext("What is a good run, and who says yes?"),
      text:
        gettext(
          "A good run finished with no warning. Cancelled and test runs count for neither side. When the numbers are met the workflow may ask, and a person who may raise levels says yes and writes down a few checks. One level at a time. After publishing, a master or the site's owner can also use \"Raise anyway\" with a reason."
        )
    }

  @doc "How long a card waits: the site's default first (empty), then the workflow's own."
  @spec card_wait_options() :: [{String.t(), String.t()}]
  def card_wait_options do
    [
      {gettext("The site default"), ""},
      {gettext("1 hour"), "1h"},
      {gettext("4 hours"), "4h"},
      {gettext("24 hours"), "24h"},
      {gettext("3 days"), "3d"}
    ]
  end

  @doc "What happens when nobody answered a card in time."
  @spec card_then_options() :: [{String.t(), String.t()}]
  def card_then_options do
    [
      {gettext("End it. The step does what it is set to do for no answer"), "stop"},
      {gettext("Ask the next person"), "next"},
      {gettext("Ask the owner"), "owner"}
    ]
  end
end
