# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.DesignSamples do
  @moduledoc """
  Automation's samples at the design's scale (`MishkaAutomation.Dev.Samples.seed/3` with
  `scale: :design`): after the samples are made, the site is filled up to the numbers of the
  design's Overview board (`board/0`), so every page reads a site as busy as the design draws it.

  ## The workflows

  The site's workflows that are not archived are counted by shown state, project and level, and
  as many more are made as the board still needs of each: 1,040 in six projects, 901 healthy, 38
  running, 5 waiting, 9 failing, 14 paused, 73 drafts, and 212, 541, 239 and 48 on levels 1 to 4.
  Three of them carry the design's names (Comment moderation, Daily digest, Order confirmation),
  the others a verb, a thing and a part of the site ("Tag new products for the shop", `names/0`).
  Each is made through the actions (`MishkaAutomation.Dev.Generator`), as
  `MishkaAutomation.Dev.Samples` makes its own: the master
  makes it (`:create`, at level 1 or 2) in the shape of a generated sample
  (`MishkaAutomation.Dev.SampleWorkflows.design/2`), its owner, a publisher of its project,
  publishes it, Alex Brandt (the site's owner) raises the ones of levels 3 and 4 a step at a time
  (`:raise_level`), and its owner pauses the paused ones. The design's other people (Yuki Tanaka,
  Paul Meyer, Rosa Lima, Kai Larsen) join their projects.

  ## The runs

  Running every run of a busy week through the engine would take hours (the engine writes about a
  hundred rows for one step), so only these go through it:

    * one run of each shape, the template: a run that finished well, one that asked a person who
      said yes, one stopped while it asked, one that held and one that failed at its outside
      action, and one that found nothing to do;
    * the newest run of each running workflow (it waits for its batch, a twelve-hour delay) and of
      each waiting one (it asks a person, so its card waits on Decisions);
    * the request to go up a level that makes the board's four (`:ask_level`, by the owner).

  Every other run is a copy of its shape's template, written in bulk, with the rows the engine
  wrote for it: the run, its step runs, its journal and, for one that asked, its card. Those are
  the engine's history, which no action writes (a run's `:start` runs it now, and no action takes
  a date), so each is the template's own record read back and drawn again by a seed generator
  (`MishkaAutomation.Dev.Generator.past_run/2` and the others), every attribute the engine wrote
  carried, and written a chunk at a time (`MishkaAutomation.Dev.Generator.seed_all/1`). A copy
  gets its own ids, number, workflow, version, owner and trigger (what started it, as
  `MishkaAutomation.Resources.Actions.Fire` says it), the names of its workflow and its thing in
  every line, and its times moved to the moment it ran. The copies are spread over the last
  `:days` days (7 by default) the way the board's pulse draws them, so that today has 8,496 runs,
  98.9% of them finished well, 41 asked a person and 12 failed, in 9 workflows; the week has 96
  failures and 268 runs that asked. A failure is only ever a failing workflow's, and its newest
  run is one; a healthy workflow ends well.

  Then the workflows are dated back to before their runs (the day each was made, its version and
  its level history), and the site's runs are numbered again in the order they began, from 1.

  Every number that cannot come from the data (spend, budgets, bots, models) stays a sample of the
  page that shows it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias MishkaAutomation.Dev.{Generator, Samples, SampleWorkflows}

  alias MishkaAutomation.{
    Plugins,
    ProjectMember,
    Run,
    RunEvent,
    StepRun,
    Trigger,
    Wait,
    Workflow
  }

  alias MishkaAutomation.Resources.Calculations.StartedByText
  alias MishkaAutomation.Resources.Changes.PutNumber
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaCmsCore.Dev.Seeds

  @board %{
    workflows: 1_040,
    projects: [
      {"Content", 312},
      {"Commerce", 248},
      {"Support", 164},
      {"Engineering", 131},
      {"Marketing", 118},
      {"Operations", 67}
    ],
    states: [healthy: 901, running: 38, waiting: 5, failing: 9, paused: 14, draft: 73],
    levels: [{1, 212}, {2, 541}, {3, 239}, {4, 48}],
    today: %{runs: 8_496, well: 8_403, failed: 12, failed_workflows: 9, asked: 41},
    week: %{failed: 96, asked: 268},
    asks: 4
  }

  @more [
    {:yuki, "yuki.tanaka", "Commerce", :editor},
    {:paul, "paul.meyer", "Support", :runner},
    {:rosa, "rosa.lima", "Marketing", :runner},
    {:kai, "kai.larsen", "Operations", :runner}
  ]

  @specials [
    %{
      name: "Comment moderation",
      thing: "new comments",
      project: "Content",
      owner: :lena,
      state: :running,
      level: 3
    },
    %{
      name: "Daily digest",
      thing: "runs of the day",
      project: "Operations",
      owner: :alex,
      state: :running,
      level: 4
    },
    %{
      name: "Order confirmation",
      thing: "paid orders",
      project: "Commerce",
      owner: :sara,
      state: :healthy,
      level: 4
    }
  ]

  @verbs [
    "Tag",
    "Summarize",
    "Translate",
    "Check",
    "Sync",
    "Archive",
    "Report",
    "Clean up",
    "Answer",
    "Draft",
    "Review",
    "Index",
    "Schedule",
    "Route",
    "Notify about"
  ]
  @things [
    "new products",
    "support tickets",
    "old drafts",
    "broken links",
    "abandoned carts",
    "release notes",
    "media files",
    "docs pages",
    "newsletter signups",
    "price changes",
    "failed payments",
    "comments",
    "redirects",
    "search terms",
    "invoices",
    "reviews"
  ]
  @scopes ["", " for the shop", " for the docs", " for the blog", " for the team"]
  @pairs length(@verbs) * length(@things)

  @hours [
    22,
    18,
    14,
    11,
    9,
    8,
    7,
    9,
    12,
    20,
    34,
    52,
    66,
    74,
    81,
    78,
    70,
    64,
    72,
    86,
    92,
    80,
    61,
    78
  ]
  @days [30, 62, 84, 58, 26, 48, 60, 40, 18, 34, 44, 30, 34, 70, 90, 64, 32, 66, 88, 60, 30, 68] ++
          [92, 66, 34, 72, 86, 60]

  @hour 3600
  @day 86_400
  @chunk 1_000

  @doc """
  The numbers of the design's Overview board the site is filled to: `:workflows`, `:projects`,
  `:states`, `:levels`, today's runs (`:today`: how many, how many finished well, failed, in how
  many workflows, and asked a person), the week's (`:week`) and the requests to go up (`:asks`).
  """
  @spec board() :: map()
  def board, do: @board

  @doc """
  The names of every workflow `fill/4` may make, so `MishkaAutomation.Dev.Samples.clear/2` finds
  them.
  """
  @spec names() :: [String.t()]
  def names, do: Enum.map(things(), & &1.name)

  @doc "The sentence each workflow `fill/4` may make is made with, by its name."
  @spec sentences() :: %{String.t() => String.t()}
  def sentences, do: Map.new(things(), &{&1.name, SampleWorkflows.describe_design(&1)})

  defp things do
    Enum.map(@specials, &Map.take(&1, [:name, :thing])) ++
      Enum.map(
        0..(@pairs * length(@scopes) - 1),
        &%{name: name(&1), thing: thing(rem(&1, @pairs))}
      )
  end

  defp name(index) do
    pair = rem(index, @pairs)
    verb = Enum.at(@verbs, rem(pair, length(@verbs)))
    "#{verb} #{thing(pair)}#{Enum.at(@scopes, div(index, @pairs))}"
  end

  defp thing(pair), do: Enum.at(@things, rem(pair * 5 + 3, length(@things)))

  @doc """
  Fills `site_id` up to the board's numbers as `master`, with the samples' `people` and `projects`
  (`%{people:, projects:}`, by key and by name); answers the names of the workflows it made.
  `opts`: `:days`, how many days of runs to write (7 by default). See the moduledoc.
  """
  @spec fill(String.t(), map(), map(), keyword()) :: [String.t()]
  def fill(site_id, master, given, opts \\ []) do
    days = Keyword.get(opts, :days, 7)
    given = %{given | people: Map.merge(given.people, more_people(site_id, master, given))}
    alex = given.people[:alex]
    answer_extra(site_id, given.people)

    made =
      timed("workflows made", fn ->
        site_id |> squares() |> plan() |> Enum.map(&make(&1, site_id, master, given))
      end)

    made = timed("levels raised", fn -> Enum.map(made, &raise_level(&1, alex)) end)
    templates = timed("templates run", fn -> templates(made, site_id) end)
    now = DateTime.utc_now()

    timed("runs written", fn -> write_runs(made, templates, site_id, now, days) end)
    timed("live runs started", fn -> live(made, site_id) end)
    made_dates(made, now, days)
    asks(made, site_id, alex)
    Enum.each(made, &pause/1)
    renumber(site_id)

    Enum.map(made, & &1.name)
  end

  defp timed(what, fun) do
    {microseconds, result} = :timer.tc(fun)
    Logger.info("Automation design samples: #{what} in #{div(microseconds, 1000)} ms")
    result
  end

  ## The people

  defp more_people(site_id, master, given) do
    users =
      Seeds.seed_role_accounts(
        site_id,
        for({_key, account, _p, _r} <- @more, do: {account, Samples.areas()})
      )

    for {user, {key, _account, project, role}} <- Enum.zip(users, @more), into: %{} do
      project_id = given.projects[project]

      if !member?(project_id, user.id, site_id) do
        [project_id: project_id, user_id: user.id, role: role, actor: master, tenant: site_id]
        |> Generator.project_member()
        |> Generator.generate()
      end

      {key, user}
    end
  end

  defp member?(project_id, user_id, site_id) do
    ProjectMember
    |> Ash.Query.filter(project_id == ^project_id and user_id == ^user_id)
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  ## The samples' cards

  # The samples leave six workflows waiting and nine step cards open; the board has five and the
  # design's deck seven. Its owner approves an older refund of Refund helper (the newer one still
  # waits) and the ticket Close solved tickets waits on.
  @answered ["Refund above the limit: order 20433", "Close ticket 88301 and tell the customer"]

  defp answer_extra(site_id, people) do
    owners = Map.new(people, fn {_key, user} -> {user.id, user} end)

    Wait
    |> Ash.Query.filter(title in ^@answered and state == :open and kind == :decision)
    |> Ash.Query.load(run: [:workflow])
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> Enum.each(fn card ->
      owner = owners[card.run.workflow.owner_id]
      card |> Generator.answer(answer: approved(), actor: owner) |> Generator.generate()
      Samples.settled(card.run, site_id)
    end)
  end

  ## What the site still needs

  defp squares(site_id) do
    Workflow
    |> Ash.Query.filter(state != :archived)
    |> Ash.Query.select([:id, :name, :level, :project_id, :state])
    |> Ash.Query.load([:shown_state, project: [:name]])
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> Enum.map(
      &%{name: &1.name, level: &1.level, state: &1.shown_state, project: &1.project.name}
    )
  end

  # What to make: the board's numbers less the site's own, each made workflow
  # `%{name:, thing:, project:, owner:, state:, level:, shape:, index:}`.
  defp plan(there) do
    taken = MapSet.new(there, & &1.name)
    specials = Enum.reject(@specials, &MapSet.member?(taken, &1.name))
    have = there ++ specials
    count = max(@board.workflows - length(have), 0)

    states = states(have, count)
    projects = need(@board.projects, have, & &1.project) |> fit(count, "Content") |> mix(:project)
    levels = levels(states, need(@board.levels, have, & &1.level) |> fit(count, 2))
    names = count |> free_names(taken) |> Enum.take(count)

    made =
      [states, projects, levels, names]
      |> Enum.zip()
      |> Enum.with_index()
      |> Enum.map(fn {{state, project, level, {name, thing}}, index} ->
        %{name: name, thing: thing, project: project, state: state, level: level, index: index}
      end)

    (specials ++ made)
    |> Enum.with_index()
    |> Enum.map(fn {entry, index} ->
      entry
      |> Map.put(:index, index)
      |> Map.put(:owner, entry[:owner] || owner(entry.project, index))
      |> Map.put(:shape, shape(entry.state, index))
    end)
  end

  # Healthy takes up what the other states leave, so a sample that already stands in a state the
  # board has enough of costs a healthy one.
  defp states(have, count) do
    others = need(Keyword.delete(@board.states, :healthy), have, & &1.state)

    others
    |> fit(count, :healthy)
    |> mix(:state)
  end

  defp need(board, have, by) do
    counts = Enum.frequencies_by(have, by)

    Enum.flat_map(board, fn {key, count} ->
      List.duplicate(key, max(count - Map.get(counts, key, 0), 0))
    end)
  end

  defp fit(list, count, pad) do
    list
    |> Enum.take(count)
    |> then(&(&1 ++ List.duplicate(pad, count - length(&1))))
  end

  defp mix(list, salt) do
    list
    |> Enum.with_index()
    |> Enum.sort_by(fn {_item, index} -> :erlang.phash2({salt, index}) end)
    |> Enum.map(&elem(&1, 0))
  end

  # The highest levels go to workflows that are published (a draft cannot be raised), in a mixed
  # order, so every state and project has some of each.
  defp levels(states, levels) do
    order =
      states
      |> Enum.with_index()
      |> Enum.sort_by(fn {state, index} -> {state == :draft, :erlang.phash2({:level, index})} end)
      |> Enum.map(&elem(&1, 1))

    by_index =
      order
      |> Enum.zip(Enum.sort(levels, :desc))
      |> Map.new()

    for {state, index} <- Enum.with_index(states) do
      level = by_index[index]
      if state == :draft, do: min(level, 2), else: level
    end
  end

  defp free_names(count, taken) do
    0..(@pairs * length(@scopes) - 1)
    |> Stream.map(&{name(&1), thing(rem(&1, @pairs))})
    |> Stream.reject(fn {name, _thing} -> MapSet.member?(taken, name) end)
    |> Enum.take(count)
  end

  defp owner(project, index) do
    {_project, members} = List.keyfind(SampleWorkflows.projects(), project, 0)
    publishers = for {key, :publisher} <- members, do: key
    Enum.at(publishers, rem(index, length(publishers)))
  end

  defp shape(:waiting, _index), do: :asks
  defp shape(:healthy, index) when rem(index, 14) == 5, do: :asks
  defp shape(state, _index), do: state

  ## Making them

  defp make(entry, site_id, master, given) do
    owner = given.people[entry.owner]

    spec =
      SampleWorkflows.design(
        %{
          name: entry.name,
          thing: entry.thing,
          project: entry.project,
          owner: entry.owner,
          kind: entry.shape,
          level: min(entry.level, 2),
          index: entry.index
        },
        given.people
      )

    workflow =
      [
        name: spec.name,
        project_id: given.projects[entry.project],
        draft: spec.draft,
        level: min(entry.level, 2),
        owner_id: owner.id,
        actor: master,
        tenant: site_id
      ]
      |> Generator.workflow()
      |> Generator.generate()
      |> publish(entry.shape, owner)

    Map.merge(entry, %{workflow: workflow, spec: spec, user: owner})
  end

  defp publish(workflow, :draft, _owner), do: workflow

  defp publish(workflow, _shape, owner),
    do: workflow |> Generator.publish(note: "First version", actor: owner) |> Generator.generate()

  defp raise_level(%{level: level, workflow: workflow} = entry, alex) when level > 2 do
    raised =
      Enum.reduce(3..level//1, workflow, fn to, workflow ->
        workflow
        |> Generator.raise_level(
          level: to,
          until: DateTime.add(DateTime.utc_now(), 45 + rem(entry.index * 7, 40), :day),
          reason: "Every run at level #{to - 1} ended well, so it may do more.",
          anyway: "Sample data: raised by its owner while its record builds up.",
          actor: alex
        )
        |> Generator.generate()
      end)

    %{entry | workflow: raised}
  end

  defp raise_level(entry, _alex), do: entry

  ## The templates

  # One run of each shape through the engine, on the first workflow of that shape: the rows each
  # copy is made from, `%{kind => %{entry:, run:, steps:, events:, waits:}}`.
  defp templates(made, site_id) do
    live = Enum.filter(made, &(&1.state in [:healthy, :failing, :running]))

    [
      {:ok, :healthy, & &1.input, nil},
      {:asked, :asks, & &1.input, :approve},
      {:stopped, :asks, & &1.input, :stop},
      {:hold, :failing, & &1.hold, nil},
      {:failed, :failing, & &1.send, nil},
      {:idle, :running, & &1.input, nil}
    ]
    |> Enum.flat_map(fn {kind, shape, input, answer} ->
      case Enum.find(live, &(&1.shape == shape)) do
        nil -> []
        entry -> [{kind, template(entry, input.(inputs(entry.spec)), answer, site_id)}]
      end
    end)
    |> Map.new()
  end

  defp inputs(spec) do
    history = Enum.map(spec.history, &elem(&1, 1))
    %{input: hd(history), hold: hd(history), send: List.last(history)}
  end

  defp template(entry, input, answer, site_id) do
    entry
    |> start(input, site_id)
    |> answer(answer, entry, site_id)
    |> rows()
    |> Map.put(:entry, entry)
  end

  defp start(entry, input, site_id) do
    [workflow_id: entry.workflow.id, input: input, actor: entry.user, tenant: site_id]
    |> Samples.started()
    |> Samples.settled(site_id)
  end

  defp answer(run, nil, _entry, _site_id), do: run

  defp answer(run, :approve, entry, site_id) do
    run
    |> card(site_id)
    |> Generator.answer(answer: approved(), actor: entry.user)
    |> Generator.generate()

    Samples.settled(run, site_id)
  end

  defp answer(run, :stop, entry, site_id) do
    run
    |> Generator.cancel(reason: SampleWorkflows.stop_reason(), actor: entry.user)
    |> Generator.generate()
    |> Samples.settled(site_id)
  end

  defp approved, do: %{"answer" => "approved"}

  defp card(run, site_id) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and state == :open and kind == :decision)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  # The rows the engine wrote for the run `run`, read back whole: what each copy is drawn from.
  defp rows(%{id: id, site_id: site_id}) do
    read = &Ash.read!(&1, tenant: site_id, authorize?: false, page: false)

    %{
      run: Ash.get!(Run, id, tenant: site_id, authorize?: false),
      steps:
        StepRun |> Ash.Query.filter(run_id == ^id) |> Ash.Query.sort(inserted_at: :asc) |> read.(),
      events: RunEvent |> Ash.Query.filter(run_id == ^id) |> Ash.Query.sort(seq: :asc) |> read.(),
      waits: Wait |> Ash.Query.filter(run_id == ^id) |> read.()
    }
  end

  ## The runs written in bulk

  # Which runs to write, `{at, entry, kind}`, then each written as a copy of its kind's template.
  defp write_runs(made, templates, site_id, now, days) do
    :rand.seed(:exsss, {1_040, 8_496, 98})
    zone = RunList.zone(site_id)
    midnight = RunList.since("today", now, zone)
    from = DateTime.add(now, -days * @day, :second)
    hours = hours(from, now)

    {today_hours, older_hours} =
      Enum.split_with(hours, &(DateTime.compare(&1.from, midnight) != :lt))

    today = today(made, site_id, midnight)

    runs =
      (today_runs(made, today, today_hours) ++ older_runs(made, today, older_hours))
      |> newest_failures()
      |> Enum.filter(fn {_at, _entry, kind} -> Map.has_key?(templates, kind) end)

    triggers = triggers(made, site_id)

    runs
    |> Enum.sort_by(fn {at, _entry, _kind} -> DateTime.to_unix(at, :microsecond) end)
    |> Enum.chunk_every(@chunk)
    |> Enum.each(&insert(&1, templates, triggers, site_id))

    analyze()
  end

  # The tables written in bulk get fresh planner statistics, as after any bulk load: without them
  # the planner still sees the tables as they were and the updates after it read every run once
  # for each run (inside a test's transaction, where autovacuum never looks, that is minutes).
  defp analyze do
    for table <- ~w(runs step_runs waits run_events) do
      repo().query!("ANALYZE mishka_automation_#{table}", [], timeout: :infinity)
    end
  end

  @doc """
  How many runs the samples write on each day before today, by date, for a fill at `now` whose
  day began at `midnight`, over `days` days.

  A whole day holds about the board's runs of today (8,496), more or less as the 7-day pulse
  draws it, whatever the hour of the fill: today holds all of the board's runs even when it is
  an hour old, so a day before it is a whole day of the 24-hour pulse, not today's hours.
  """
  @spec runs_per_day(DateTime.t(), DateTime.t(), pos_integer()) :: %{
          Date.t() => non_neg_integer()
        }
  def runs_per_day(now, midnight, days) do
    now
    |> DateTime.add(-days * @day, :second)
    |> hours(now)
    |> Enum.filter(&(DateTime.compare(&1.from, midnight) == :lt))
    |> Enum.group_by(&DateTime.to_date(&1.from))
    |> Map.new(fn {date, hours} -> {date, older_total(hours)} end)
  end

  # The runs over hours before today: the board's runs of today for each whole day's weight of the
  # 24-hour pulse.
  defp older_total(hours),
    do: round(@board.today.runs * weight(hours) / Enum.sum(@hours))

  # The site's hours over the span, each with its share of the board's pulse: the last 24 by the
  # hours of the 24-hour pulse, the older ones by the six-hour bars of the 7-day pulse.
  defp hours(from, now) do
    first = %{DateTime.truncate(now, :second) | minute: 0, second: 0}
    count = div(DateTime.diff(now, from, :second), @hour) + 1
    mean = Enum.sum(@hours) / length(@hours)
    mean_days = Enum.sum(@days) / length(@days)

    for back <- (count - 1)..0//-1,
        start = DateTime.add(first, -back * @hour, :second),
        DateTime.compare(DateTime.add(start, @hour, :second), from) == :gt do
      weight =
        case back do
          back when back < 24 -> Enum.at(@hours, 23 - back)
          back -> Enum.at(@days, max(27 - div(back, 6), 0)) / mean_days * mean
        end

      to = Enum.min([DateTime.add(start, @hour, :second), now], DateTime)
      span = DateTime.diff(to, start, :second)
      %{from: start, to: to, weight: weight * span / @hour}
    end
  end

  # What today already holds (the samples, the templates) and what the live runs will add.
  defp today(made, site_id, midnight) do
    query = Ash.Query.filter(Run, inserted_at >= ^midnight)

    counts =
      Ash.aggregate!(
        query,
        [
          {:total, :count},
          {:failed, :count, query: Ash.Query.filter(query, state == :failed)},
          {:well, :count, query: Ash.Query.filter(query, state == :succeeded and not sandbox)},
          {:asked, :count,
           query: Ash.Query.filter(query, state == :succeeded and asked and not sandbox)}
        ],
        tenant: site_id,
        authorize?: false
      )

    failed_in =
      query
      |> Ash.Query.filter(state == :failed)
      |> Ash.Query.select([:workflow_id])
      |> Ash.read!(tenant: site_id, authorize?: false, page: false)
      |> MapSet.new(& &1.workflow_id)

    live = Enum.count(made, &(&1.state in [:running, :waiting]))
    board = @board.today
    total = board.runs - counts.total - live
    failed = max(board.failed - counts.failed, 0)
    asked = max(board.asked - counts.asked, 0)
    well = max(board.well - counts.well, asked)

    %{
      total: total,
      failed: failed,
      failed_workflows: max(board.failed_workflows - MapSet.size(failed_in), 0),
      failed_in: failed_in,
      asked: asked,
      ok: well - asked,
      stopped: max(total - well - failed, 0)
    }
  end

  defp today_runs(made, today, hours) do
    failing = Enum.filter(made, &(&1.state == :failing))
    fresh = Enum.reject(failing, &MapSet.member?(today.failed_in, &1.workflow.id))
    picked = Enum.take(fresh, today.failed_workflows)
    extra = max(today.failed - length(picked), 0)

    failures =
      Enum.map(picked, &{at(hours), &1, :failed}) ++
        for _run <- 1..extra//1, do: {at(hours), pick(picked, failing), :failed}

    failures ++
      runs(today.asked, :asked, asking(made), hours) ++
      runs(today.stopped, :stopped, stopping(made), hours) ++
      runs(today.ok, nil, working(made, :today), hours)
  end

  defp older_runs(made, today, hours) do
    total = older_total(hours)
    failed = @board.week.failed - @board.today.failed
    asked = @board.week.asked - @board.today.asked
    stopped = round(total * today.stopped / max(today.total, 1))
    failing = Enum.filter(made, &(&1.state == :failing))

    runs(failed, :failed, failing, hours) ++
      runs(asked, :asked, asking(made), hours) ++
      runs(stopped, :stopped, stopping(made), hours) ++
      runs(max(total - failed - asked - stopped, 0), nil, working(made, :older), hours)
  end

  defp asking(made),
    do: Enum.filter(made, &(&1.shape == :asks and &1.state in [:healthy, :waiting]))

  defp stopping(made), do: Enum.filter(made, &(&1.shape == :asks and &1.state == :healthy))

  # The workflows whose runs end well without asking: today a failing one only fails (its newest
  # run is a failure) and a paused one runs no more.
  defp working(made, :today),
    do: Enum.filter(made, &(&1.shape != :asks and &1.state in [:healthy, :running]))

  defp working(made, :older),
    do:
      Enum.filter(
        made,
        &(&1.shape != :asks and &1.state in [:healthy, :failing, :running, :paused])
      )

  # `count` runs over `hours`, each at a time drawn by the hours' weights and of a workflow of
  # `pool` drawn by its weight; `kind` nil is the pool's own way of ending well.
  defp runs(_count, _kind, [], _hours), do: []

  defp runs(count, kind, pool, hours) do
    weighted = weights(pool)
    for _run <- 1..count//1, entry = draw(weighted), do: {at(hours), entry, kind || ok(entry)}
  end

  defp ok(%{shape: :failing}), do: :hold
  defp ok(%{shape: :running}), do: :idle
  defp ok(_entry), do: :ok

  defp weights(pool) do
    {list, total} =
      Enum.map_reduce(pool, 0, fn entry, sum ->
        weight = 1 + rem(entry.index * 7, 60)
        {{sum + weight, entry}, sum + weight}
      end)

    {list, total}
  end

  defp draw({list, total}) do
    point = :rand.uniform(total)
    Enum.find_value(list, fn {upto, entry} -> if point <= upto, do: entry end)
  end

  defp pick([], pool), do: Enum.random(pool)
  defp pick(picked, _pool), do: Enum.random(picked)

  defp weight(hours), do: Enum.sum_by(hours, & &1.weight)

  defp at(hours) do
    total = weight(hours)
    point = :rand.uniform() * total

    hour =
      Enum.reduce_while(hours, 0.0, fn hour, sum ->
        if sum + hour.weight >= point, do: {:halt, hour}, else: {:cont, sum + hour.weight}
      end)

    hour = if is_map(hour), do: hour, else: List.last(hours)
    span = max(DateTime.diff(hour.to, hour.from, :millisecond) - 1, 1)
    DateTime.add(hour.from, :rand.uniform(span), :millisecond)
  end

  # A failing workflow's newest run is a failure: a run of it that ended well after its newest
  # failure goes to a healthy workflow at the same time.
  defp newest_failures(runs) do
    last =
      for {at, %{state: :failing} = entry, :failed} <- runs, reduce: %{} do
        acc -> Map.update(acc, entry.index, at, &Enum.max([&1, at], DateTime))
      end

    healthy =
      runs
      |> Enum.map(&elem(&1, 1))
      |> Enum.filter(&(&1.state == :healthy and &1.shape == :healthy))
      |> Enum.uniq_by(& &1.index)

    Enum.map(runs, &after_failure(&1, last, healthy))
  end

  defp after_failure({at, %{state: :failing} = entry, :hold} = run, last, healthy) do
    newest = last[entry.index]

    if newest && DateTime.after?(at, newest), do: {at, Enum.random(healthy), :ok}, else: run
  end

  defp after_failure(run, _last, _healthy), do: run

  defp triggers(made, site_id) do
    ids = Enum.map(made, & &1.workflow.id)

    Trigger
    |> Ash.Query.filter(workflow_id in ^ids and is_nil(removed_at))
    |> Ash.Query.select([:workflow_id, :type, :title])
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> Map.new(&{&1.workflow_id, &1})
  end

  ## The copies

  # Each chunk is numbered after the site's highest run under the site's numbering lock, so a run
  # a running server starts meanwhile takes the next number. The runs go first, then what belongs
  # to them: their step runs, their cards and their journal, whose lines name a step run.
  defp insert(chunk, templates, triggers, site_id) do
    repo().transaction(
      fn ->
        PutNumber.lock(repo(), site_id)
        highest = Ash.max!(Run, :number, tenant: site_id, authorize?: false) || 0
        copies = chunk |> Enum.with_index(highest + 1) |> copies(templates, triggers)

        for part <- [:run, :steps, :waits, :events],
            do: copies |> Enum.flat_map(&List.wrap(Map.fetch!(&1, part))) |> Generator.seed_all()
      end,
      timeout: :infinity
    )
  end

  defp copies(chunk, templates, triggers) do
    Enum.map(chunk, fn {{at, entry, kind}, number} ->
      copy(templates[kind], entry, at, number, triggers)
    end)
  end

  defp copy(template, entry, at, number, triggers) do
    run = template.run
    shift = DateTime.diff(at, run.inserted_at, :microsecond)
    id = Ash.UUIDv7.generate(at)
    {kind, label} = started_by(entry, triggers)
    labels = labels(template.entry, entry) ++ [{run.id, id}]
    owner = entry.user.id

    changes =
      run
      |> moved(shift)
      |> Map.merge(%{
        id: id,
        number: number,
        workflow_id: entry.workflow.id,
        version_id: entry.workflow.live_version_id,
        started_by_kind: kind,
        started_by_label: label,
        started_by_id: owner,
        stopped_by_id: run.stopped_by_id && owner,
        level_at_start: entry.level,
        input: relabel(run.input, labels),
        data: relabel(run.data, labels),
        error: relabel(run.error, labels),
        pieces_forgotten_at: forgotten(run.finished_at, shift)
      })

    steps = Map.new(template.steps, &{&1.id, Ash.UUIDv7.generate(at)})

    %{
      run: Generator.past_run(run, changes),
      steps: Enum.map(template.steps, &step(&1, steps, id, shift, labels)),
      events:
        Enum.map(template.events, &event(&1, steps, id, shift, labels, {kind, label, entry})),
      waits: Enum.map(template.waits, &wait(&1, changes, shift, labels, owner))
    }
  end

  defp step(step, ids, run_id, shift, labels) do
    changes =
      step
      |> moved(shift)
      |> Map.merge(%{
        id: ids[step.id],
        run_id: run_id,
        key: relabel(step.key, labels),
        execution_id: relabel(step.execution_id, labels),
        input: relabel(step.input, labels),
        output: relabel(step.output, labels),
        checkpoint: relabel(step.checkpoint, labels),
        error: relabel(step.error, labels)
      })

    Generator.past_step_run(step, changes)
  end

  defp event(%{kind: "run_started"} = event, ids, run_id, shift, labels, {kind, label, entry}) do
    started = %{started_by_kind: kind, started_by_label: label, started_by: entry.user}
    who = StartedByText.text(started, nil)

    Generator.past_event(
      event,
      event
      |> changes(ids, run_id, shift, labels)
      |> Map.merge(%{
        message: gettext("Run started by {$who}", who: who),
        meta: Map.put(event.meta, "started_by_kind", Atom.to_string(kind))
      })
    )
  end

  defp event(event, ids, run_id, shift, labels, _start),
    do: Generator.past_event(event, changes(event, ids, run_id, shift, labels))

  defp changes(event, ids, run_id, shift, labels) do
    event
    |> moved(shift)
    |> Map.merge(%{
      run_id: run_id,
      step_run_id: event.step_run_id && ids[event.step_run_id],
      key: relabel(event.key, labels),
      message: relabel(event.message, labels),
      meta: relabel(event.meta, labels)
    })
  end

  defp wait(wait, run, shift, labels, owner) do
    changes =
      wait
      |> moved(shift)
      |> Map.merge(%{
        id: Ash.UUIDv7.generate(),
        run_id: run.id,
        workflow_id: run.workflow_id,
        key: relabel(wait.key, labels),
        decision: relabel(wait.decision, labels),
        title: relabel(wait.title, labels),
        asked: relabel(wait.asked, labels),
        answer: relabel(wait.answer, labels),
        answered_by_id: wait.answered_by_id && owner
      })

    Generator.past_card(wait, changes)
  end

  # Every time of `record`'s own attributes, moved by `shift` microseconds.
  defp moved(%resource{} = record, shift) do
    for name <- Ash.Resource.Info.attribute_names(resource),
        %DateTime{} = at <- [Map.get(record, name)],
        into: %{},
        do: {name, DateTime.add(at, shift, :microsecond)}
  end

  defp forgotten(nil, _shift), do: nil
  defp forgotten(at, shift), do: DateTime.add(at, shift + 600_000_000, :microsecond)

  defp started_by(entry, triggers) do
    case triggers[entry.workflow.id] do
      %{type: type, title: title} when type != "manual" ->
        case Plugins.fetch(:trigger_types, type) do
          {:ok, module} -> {module.info().started_by, title}
          :error -> {:person, nil}
        end

      _by_hand ->
        {:person, nil}
    end
  end

  # What a copy says differently from its template: its workflow's name, thing, project and owner.
  defp labels(from, to) do
    [
      {from.name, to.name},
      {from.thing, to.thing},
      {from.project, to.project},
      {from.user.id, to.user.id},
      {MishkaAutomation.People.display(from.user), MishkaAutomation.People.display(to.user)}
    ]
    |> Enum.reject(fn {old, new} -> old == new end)
  end

  defp relabel(value, labels) when is_binary(value),
    do: Enum.reduce(labels, value, fn {old, new}, text -> String.replace(text, old, new) end)

  defp relabel(value, labels) when is_list(value), do: Enum.map(value, &relabel(&1, labels))

  defp relabel(value, labels) when is_map(value) and not is_struct(value),
    do: Map.new(value, fn {key, item} -> {key, relabel(item, labels)} end)

  defp relabel(value, _labels), do: value

  ## The live runs, the requests, the pauses

  # Each running workflow's newest run waits for its batch, each waiting one's for a person.
  defp live(made, site_id) do
    for %{state: state} = entry <- made, state in [:running, :waiting] do
      [{:run, input, _answers} | _rest] = Enum.map(entry.spec.now, &with_answers/1)
      start(entry, input, site_id)
    end
  end

  defp with_answers({:run, input}), do: {:run, input, []}
  defp with_answers(run), do: run

  defp asks(made, site_id, alex) do
    open =
      Wait
      |> Ash.Query.filter(purpose == :level and state == :open)
      |> Ash.count!(tenant: site_id, authorize?: false)

    made
    |> Enum.filter(&(&1.state == :healthy and &1.shape == :healthy and &1.level == 2))
    |> Enum.reduce_while(@board.asks - open, fn
      _entry, 0 ->
        {:halt, 0}

      entry, left ->
        asked =
          entry.workflow
          |> Generator.ask_level(
            to_id: alex.id,
            reason: "It ran for weeks at level 2 and every run ended well.",
            actor: entry.user
          )
          |> Enum.at(0)
          |> Ash.update()

        case asked do
          {:ok, _asked} -> {:cont, left - 1}
          {:error, _refused} -> {:cont, left}
        end
    end)
  end

  defp pause(%{state: :paused} = entry) do
    entry.workflow
    |> Generator.pause(reason: "Paused until the next season.", actor: entry.user)
    |> Generator.generate()
  end

  defp pause(_entry), do: :ok

  ## The dates

  # Each workflow made here was made, published and raised before its runs: weeks to months ago.
  defp made_dates(made, now, days) do
    {ids, ats} =
      made
      |> Enum.map(fn entry ->
        back = (days + 3 + rem(entry.index * 37, 200)) * @day

        {Ecto.UUID.dump!(entry.workflow.id),
         now |> DateTime.add(-back, :second) |> DateTime.to_naive()}
      end)
      |> Enum.unzip()

    for sql <- [
          "UPDATE mishka_automation_workflows t SET inserted_at = v.at FROM unnest($1::uuid[], $2::timestamp[]) AS v(id, at) WHERE t.id = v.id",
          "UPDATE mishka_automation_versions t SET published_at = v.at + interval '1 day' FROM unnest($1::uuid[], $2::timestamp[]) AS v(id, at) WHERE t.workflow_id = v.id",
          ~s|UPDATE mishka_automation_level_changes t SET inserted_at = v.at FROM unnest($1::uuid[], $2::timestamp[]) AS v(id, at) WHERE t.workflow_id = v.id AND t."from" IS NULL|,
          ~s|UPDATE mishka_automation_level_changes t SET inserted_at = v.at + make_interval(days => t.level::int) FROM unnest($1::uuid[], $2::timestamp[]) AS v(id, at) WHERE t.workflow_id = v.id AND t.kind = 'raised'|
        ] do
      repo().query!(sql, [ids, ats], timeout: :infinity)
    end
  end

  # The site's runs numbered again in the order they began, the oldest 1: the samples' runs
  # made today and the copies dated back then read in order.
  defp renumber(site_id) do
    id = Ecto.UUID.dump!(site_id)

    repo().transaction(
      fn ->
        PutNumber.lock(repo(), site_id)

        repo().query!(
          "UPDATE mishka_automation_runs SET number = number + 1000000000 WHERE site_id = $1",
          [id],
          timeout: :infinity
        )

        repo().query!(
          """
          UPDATE mishka_automation_runs t SET number = s.rank
          FROM (SELECT id, row_number() OVER (ORDER BY inserted_at, id) AS rank
                FROM mishka_automation_runs WHERE site_id = $1) AS s
          WHERE t.id = s.id
          """,
          [id],
          timeout: :infinity
        )
      end,
      timeout: :infinity
    )
  end

  defp repo, do: AshPostgres.DataLayer.Info.repo(Run, :mutate)
end
