# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Overview.Page do
  @moduledoc """
  What the Overview (#27, board 2) reads, and its words: the band of numbers, the floor of
  workflows, the pulse of runs, the cards waiting for the reader, the lanes that need them first,
  the trust ladder and the month's spend. Every read is the person's own, through the reads the pages it links to
  use, so each number is the one its page shows: a site admin reads their site, a master the site
  picked, or every site on All sites.

  ## Reads

  The page reads in eight parts (`reads/0`), each on its own (`fetch/4`), so a part that fails
  leaves the others drawn and is read again alone: `:floor`, `:runs`, `:pulse`, `:waiting`,
  `:lanes`, `:trust`, `:spend` and `:bots`. Each answers `{:ok, value}`, or `{:error, reason}` when its own read
  fails; nothing that failed is turned into an empty list or a zero. A person is read only the parts
  whose page they may open (`reads/1`).

  ## Queries

  `read/2` reads the page in about twenty-one queries (one more while a workflow fails, and those of the
  teams once the site has one), whatever the number of workflows, runs and teams:

    * the floor (`squares/1`): one read of every workflow that is not archived, its name, level,
      project, site and shown state only, and one of their projects' names. Its states count the
      chips as the Workflows list counts them (`MishkaAutomation.Workflow.Page.Lanes.state_counts/1`)
      and its levels the ladder as Autonomy levels does
      (`MishkaAutomationWeb.Trust.Page.ladder/1`), so neither is read again.
    * the floor's paging (`floor_view/4`) cuts what the page draws to what the reader opened; it
      reads nothing.
    * the runs (`MishkaAutomation.Run.List.run_counts/3`, the Runs page's tiles): one aggregate
      read for today (the band), and one for the last 7 days while the pulse shows them; over the
      last 24 hours the three numbers under the pulse are summed from its bars, no query.
    * the pulse (`pulse/3`): one aggregate read of the runs, three counts per bar.
    * the cards waiting (`waiting/1`): the first three of the deck of Decisions
      (`MishkaAutomation.Wait`'s `:deck_waiting`), and one aggregate read of the whole deck for
      their count and the soonest end (`MishkaAutomation.Run.List.cards/3`), two queries.
    * the lanes (`lanes/1`): the first six rows of the Workflows list in its own order, one read
      and one for each relationship a lane shows (`lane_loads/1`), seven queries.
    * the failing callout's drop (`drop/2`): one read of the ledger, only when a workflow fails.
    * the trust note (`trust/1`): one count of the requests to go up and one aggregate read of the
      ledger (`MishkaAutomationWeb.Trust.Page.ledger_counts/2`).
    * the spend (`MishkaAutomation.Spend.Page.month/3`): one aggregate read of the month's day
      lines and one of the site's month budget; none for a reader who may not read usage
      (`MishkaAutomation.Spend.Page.reads?/1`), whose part is nil.
    * the bots on duty (`MishkaAutomationWeb.Bots.Duty.read/1`): the first four teams with their numbers and
      their bots' states, and the numbers of every bot.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.{LevelChange, People, Run, Scope, Wait, Workflow}
  alias MishkaAutomation.Resources.Fragments.WorkflowNeeds
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomation.Workflow.Page.Lanes
  alias MishkaAutomationWeb.Bots.Duty
  alias MishkaAutomationWeb.Decisions.Asker
  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.Run.Words
  alias MishkaAutomationWeb.SidebarMenu
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Trust.Page, as: TrustPage
  alias MishkaCmsCore.Runtime.States.SiteState

  @floors ~w(project level site)
  @pulses ~w(24h 7d)
  @reads [:floor, :runs, :pulse, :waiting, :lanes, :trust, :spend, :bots]
  @lanes 6
  @waiting 3
  @per_row %{"project" => 20, "level" => 32, "site" => 52}
  @first_lines 25
  @more_lines 25
  @group_page %{"project" => 6, "level" => 4, "site" => 2}

  @doc """
  The range of the Runs list (`MishkaAutomation.Run.List.ranges/0`) a span of the pulse covers:
  `week` for the last 7 days, `24h` for the last 24 hours.
  """
  @spec pulse_range(String.t()) :: String.t()
  def pulse_range("7d"), do: "week"
  def pulse_range(_day), do: "24h"

  @doc "The groupings of the floor: by project, by level, and by site for a master on All sites."
  @spec floors() :: [String.t()]
  def floors, do: @floors

  @doc "The spans of the pulse: the last 24 hours, the last 7 days."
  @spec pulses() :: [String.t()]
  def pulses, do: @pulses

  @doc "The parts the page reads, each on its own: see the moduledoc."
  @spec reads() :: [atom()]
  def reads, do: @reads

  @doc """
  The parts `user` is shown: those whose numbers open a page they may open
  (`MishkaAutomationWeb.SidebarMenu.opens?/2`). The floor, the lanes and the ladder are the
  workflows', the numbers and the pulse the runs', the cards the decisions'; the month's spend asks a
  reader of usage who may open Trust and budgets.
  """
  @spec reads(map() | nil) :: [atom()]
  def reads(user), do: Enum.filter(@reads, &shown?(&1, user))

  defp shown?(part, user) when part in [:floor, :lanes, :trust],
    do: SidebarMenu.opens?(user, "automation.workflows")

  defp shown?(part, user) when part in [:runs, :pulse],
    do: SidebarMenu.opens?(user, "automation.runs")

  defp shown?(:waiting, user), do: SidebarMenu.opens?(user, "automation.decisions")

  defp shown?(:spend, user),
    do: SpendPage.reads?(user) and SidebarMenu.opens?(user, "automation.trust")

  defp shown?(:bots, user), do: SidebarMenu.opens?(user, "automation.bots")

  @doc """
  One part of the page for `user`, the pulse over `pulse` (`"24h"` or `"7d"`):

    * `:floor` - `squares/1`;
    * `:runs` - today's runs (`MishkaAutomation.Run.List.run_counts/3`);
    * `:pulse` - `%{bars:, runs:}`: the bars of `pulse/3`, and the runs of the same span: summed
      from the bars over the last 24 hours (the Runs list's `24h`, which starts at the first bar),
      `MishkaAutomation.Run.List.run_counts/3` of the last 7 days (`pulse_range/1`);
    * `:waiting` - `waiting/2`;
    * `:lanes` - `%{lanes:, drop:}`: `lanes/1` and the drop of the first one (`drop/2`);
    * `:trust` - `trust/2`;
    * `:spend` - the month's spend (`MishkaAutomation.Spend.Page.month/3`), nil for a reader who
      may not read usage;
    * `:bots` - `MishkaAutomationWeb.Bots.Duty.read/1`, nil for a reader of the chat platforms alone.

  Answers `{:error, reason}` when its own read fails.
  """
  @spec fetch(atom(), map(), String.t(), DateTime.t()) :: {:ok, term()} | {:error, term()}
  def fetch(part, user, pulse \\ "24h", now \\ DateTime.utc_now())

  def fetch(:floor, user, _pulse, _now), do: squares(user)
  def fetch(:bots, user, _pulse, _now), do: {:ok, Duty.read(user)}
  def fetch(:runs, user, _pulse, _now), do: {:ok, RunList.run_counts(user, "today")}

  def fetch(:pulse, user, "7d", now) do
    with {:ok, bars} <- pulse(user, "7d", now) do
      {:ok, %{bars: bars, runs: RunList.run_counts(user, pulse_range("7d"))}}
    end
  end

  def fetch(:pulse, user, span, now) do
    with {:ok, bars} <- pulse(user, span, now), do: {:ok, %{bars: bars, runs: bar_runs(bars)}}
  end

  def fetch(:waiting, user, _pulse, _now), do: waiting(user)

  def fetch(:lanes, user, _pulse, _now) do
    with {:ok, lanes} <- lanes(user),
         {:ok, drop} <- drop(user, lanes) do
      {:ok, %{lanes: lanes, drop: drop}}
    end
  end

  def fetch(:trust, user, _pulse, now), do: trust(user, now)

  def fetch(:spend, user, _pulse, now) do
    case SpendPage.reads?(user) do
      true -> {:ok, SpendPage.month(user.site_id, user, now)}
      false -> {:ok, nil}
    end
  end

  @doc """
  Everything the page shows for `user`, the pulse over `pulse` (`"24h"` or `"7d"`): `%{floor:,
  runs:, pulse_runs:, pulse:, waiting:, lanes:, drop:, trust:, spend:}`, each part read as `fetch/4` reads it
  and nil when it failed. See the moduledoc for its queries.
  """
  @spec read(map(), String.t()) :: map()
  def read(user, pulse \\ "24h") do
    now = DateTime.utc_now()

    got =
      Map.new(@reads, fn part ->
        case fetch(part, user, pulse, now) do
          {:ok, value} -> {part, value}
          {:error, _reason} -> {part, nil}
        end
      end)

    %{
      floor: got.floor,
      runs: got.runs,
      pulse_runs: got.pulse && got.pulse.runs,
      pulse: got.pulse && got.pulse.bars,
      waiting: got.waiting,
      lanes: got.lanes && got.lanes.lanes,
      drop: got.lanes && got.lanes.drop,
      trust: got.trust,
      spend: got.spend
    }
  end

  ## The floor

  @doc """
  Every workflow `user` reads that is not archived, in the Workflows list's order (failing,
  waiting, running, then the newest), each as `%{id:, name:, level:, state:, project_id:,
  project:, site_id:}`. Two queries.
  """
  @spec squares(map()) :: {:ok, [map()]} | {:error, term()}
  def squares(user) do
    opts = Reads.reader(user)

    Workflow
    |> Ash.Query.for_read(RunList.read(user, :lanes), %{}, opts)
    |> Ash.Query.unset([:load, :sort])
    |> Ash.Query.filter(state != :archived)
    |> Ash.Query.select([:id, :name, :level, :project_id, :site_id, :state])
    |> Ash.Query.load([:shown_state, project: [:name]])
    |> Ash.Query.sort(urgency: :asc, inserted_at: :desc, id: :asc)
    |> Ash.read(opts ++ [page: false])
    |> case do
      {:ok, workflows} -> {:ok, Enum.map(workflows, &square/1)}
      {:error, error} -> {:error, error}
    end
  end

  defp square(workflow) do
    %{
      id: workflow.id,
      name: workflow.name,
      level: workflow.level,
      state: workflow.shown_state,
      project_id: workflow.project_id,
      project: (workflow.project && workflow.project.name) || gettext("No project"),
      site_id: workflow.site_id
    }
  end

  @doc "How many of `squares` are in each shown state: `%{healthy: 9, failing: 1, ...}`."
  @spec state_counts([map()]) :: %{atom() => non_neg_integer()}
  def state_counts(squares) do
    counts = Enum.frequencies_by(squares, & &1.state)
    Map.new(Lanes.states(), &{&1, Map.get(counts, &1, 0)})
  end

  @doc "How many of `squares` stand on each level: `%{1 => 4, 2 => 0, 3 => 1, 4 => 0}`."
  @spec level_counts([map()]) :: %{pos_integer() => non_neg_integer()}
  def level_counts(squares) do
    counts = Enum.frequencies_by(squares, & &1.level)
    Map.new(1..4, &{&1, Map.get(counts, &1, 0)})
  end

  @doc """
  The groups of the floor by `by` (`"project"`, `"level"` or `"site"`), each `%{key:, name:,
  squares:, failing:, waiting:}`: projects and sites by how many workflows they hold, levels in
  order with an empty one kept.
  """
  @spec groups([map()], String.t()) :: [map()]
  def groups(squares, "level") do
    by_level = Enum.group_by(squares, & &1.level)

    for level <- Design.levels() do
      entry = Design.level(level)
      name = entry.label <> " · " <> String.downcase(entry.rule, :default)
      group(to_string(level), name, Map.get(by_level, level, []))
    end
  end

  def groups(squares, "site") do
    squares
    |> Enum.group_by(& &1.site_id)
    |> Enum.map(fn {site_id, members} -> group(site_id, site_name(site_id), members) end)
    |> Enum.sort_by(&{-length(&1.squares), &1.name})
  end

  def groups(squares, _project) do
    squares
    |> Enum.group_by(& &1.project_id)
    |> Enum.map(fn {id, [first | _rest] = members} -> group(id, first.project, members) end)
    |> Enum.sort_by(&{-length(&1.squares), &1.name})
  end

  @doc """
  How many squares one line of a group holds on the floor `by` (`"project"`, `"level"` or
  `"site"`): the columns of the grid its group draws (`MishkaAutomationWeb.Overview.Parts`).
  """
  @spec per_row(String.t()) :: pos_integer()
  def per_row(by), do: Map.get(@per_row, by, @per_row["project"])

  @doc """
  How many lines of squares each group shows before the reader asks for more: 25, so a group
  of a few hundred workflows is drawn whole and only a very large one asks for more.
  """
  @spec first_lines() :: pos_integer()
  def first_lines, do: @first_lines

  @doc "How many lines of squares one press of a group's \"Show more\" adds: 25."
  @spec more_lines() :: pos_integer()
  def more_lines, do: @more_lines

  @doc """
  How many groups the floor `by` shows at first and one press of "Show more groups" adds: two
  rows of its grid, 6 by project (three columns), 4 by level (two), 2 by site (one).
  """
  @spec group_page(String.t()) :: pos_integer()
  def group_page(by), do: Map.get(@group_page, by, @group_page["project"])

  @doc """
  The floor as the page draws it: only what the reader has opened, so a site with thousands of
  workflows sends a few hundred squares.

  `squares` are the floor's squares, `by` its grouping, `lit` the state the reader lit (`:all` or
  a state: the floor then holds only the squares of that state and the groups that have one, so
  the counts and the pages follow it) and `open` what the reader pressed: `%{groups:, lines:}`,
  the pages of groups shown (1 at first) and, for each group key (`to_string/1`), the pages of
  lines added to its first ones.

  Answers `%{groups:, hidden_groups:, next_groups:}`. Each group is `groups/2`'s with `squares`
  cut to the lines shown and `total:` (its squares), `left:` (those not shown) and `next:` (those
  the next press adds).
  """
  @spec floor_view([map()], String.t(), atom(), %{groups: pos_integer(), lines: map()}) :: %{
          groups: [map()],
          hidden_groups: non_neg_integer(),
          next_groups: non_neg_integer()
        }
  def floor_view(squares, by, lit, open) do
    groups = lit_groups(squares, by, lit)
    page = group_page(by)
    shown = Enum.take(groups, page * open.groups)
    hidden = length(groups) - length(shown)
    per_row = per_row(by)

    %{
      groups:
        Enum.map(shown, &page_group(&1, per_row, Map.get(open.lines, to_string(&1.key), 0))),
      hidden_groups: hidden,
      next_groups: min(hidden, page)
    }
  end

  defp lit_groups(squares, by, :all), do: groups(squares, by)

  defp lit_groups(squares, by, lit) do
    squares
    |> Enum.filter(&(&1.state == lit))
    |> groups(by)
    |> Enum.reject(&(&1.squares == []))
  end

  defp page_group(group, per_row, opened) do
    total = length(group.squares)
    lines = @first_lines + opened * @more_lines
    shown = Enum.take(group.squares, lines * per_row)
    left = total - length(shown)

    group
    |> Map.put(:squares, shown)
    |> Map.put(:total, total)
    |> Map.put(:left, left)
    |> Map.put(:next, min(left, @more_lines * per_row))
  end

  defp group(key, name, squares) do
    counts = Enum.frequencies_by(squares, & &1.state)

    %{
      key: key,
      name: name,
      squares: squares,
      failing: Map.get(counts, :failing, 0),
      waiting: Map.get(counts, :waiting, 0)
    }
  end

  @doc "The name of a site, from the site cache (no query)."
  @spec site_name(String.t() | nil) :: String.t()
  def site_name(site_id) when is_binary(site_id) do
    case SiteState.get(site_id) do
      {:ok, %{name: name}} when is_binary(name) -> name
      _missing -> gettext("A site")
    end
  end

  def site_name(_site_id), do: gettext("A site")

  @doc "How many sites a master on All sites reads: the active ones, from the site cache."
  @spec site_count() :: non_neg_integer()
  def site_count, do: length(SiteState.get_active_sites())

  ## The pulse

  @doc """
  The runs `user` reads over `span`, as the pulse's bars: for `"24h"` one bar a clock hour of the
  site's zone, the last one this hour so far; for `"7d"` one bar each six hours, 28 of them. Each
  bar is `%{at:, ok:, asked:, failed:, total:, now?:}`: the runs that started in it and finished
  well, that finished after asking a person, that failed, and all of them. One aggregate read.
  """
  @spec pulse(map(), String.t(), DateTime.t()) :: {:ok, [map()]} | {:error, term()}
  def pulse(user, span, now \\ DateTime.utc_now()) do
    zone = RunList.zone(user.site_id)
    starts = starts(span, now, zone)
    edges = Enum.zip(starts, tl(starts) ++ [DateTime.add(now, 1, :second)])
    opts = Reads.reader(user)

    aggregates =
      edges
      |> Enum.with_index()
      |> Enum.flat_map(fn {{from, to}, index} -> bar_counts(from, to, index) end)

    read =
      Run
      |> Ash.Query.for_read(RunList.read(user, :list), %{}, opts)
      |> Ash.Query.unset([:sort, :load])
      |> Ash.Query.filter(inserted_at >= ^hd(starts))
      |> Ash.aggregate(aggregates, opts)

    with {:ok, counts} <- read, do: {:ok, bars(edges, counts, zone)}
  end

  defp bars(edges, counts, zone) do
    last = length(edges) - 1

    for {{from, _to}, index} <- Enum.with_index(edges) do
      %{
        at: local(from, zone),
        ok: Map.get(counts, Reads.key(:ok, index)) || 0,
        asked: Map.get(counts, Reads.key(:asked, index)) || 0,
        warned: Map.get(counts, Reads.key(:warned, index)) || 0,
        failed: Map.get(counts, Reads.key(:failed, index)) || 0,
        total: Map.get(counts, Reads.key(:total, index)) || 0,
        now?: index == last
      }
    end
  end

  defp bar_counts(from, to, index) do
    span = Ash.Query.filter(Run, inserted_at >= ^from and inserted_at < ^to)
    done = Ash.Query.filter(span, state == :succeeded and not sandbox)
    calm = Ash.Query.filter(done, not warned)

    [
      {Reads.key(:ok, index), :count, query: Ash.Query.filter(calm, not asked)},
      {Reads.key(:asked, index), :count, query: Ash.Query.filter(calm, asked)},
      {Reads.key(:warned, index), :count, query: Ash.Query.filter(done, warned)},
      {Reads.key(:failed, index), :count,
       query: Ash.Query.filter(span, state == :failed and not sandbox)},
      {Reads.key(:total, index), :count, query: span}
    ]
  end

  # The numbers under the bars, as `MishkaAutomation.Run.List.run_counts/3` names them: finished
  # well (a person asked or not, warned ones aside), asked a person, failed, each with no sandbox run,
  # and all; the share is of those that ended.
  defp bar_runs(bars) do
    sum = fn key -> Enum.sum_by(bars, &Map.fetch!(&1, key)) end
    well = sum.(:ok) + sum.(:asked)
    failed = sum.(:failed)
    ended = well + sum.(:warned) + failed

    %{
      well: well,
      asked: sum.(:asked),
      failed: failed,
      total: sum.(:total),
      well_share: if(ended > 0, do: well / ended)
    }
  end

  # Where each bar starts, in UTC: the clock hours (or the six-hour blocks) of the site's zone, the
  # last one holding `now`.
  defp starts(span, now, zone) do
    {count, hours} = if span == "7d", do: {28, 6}, else: {24, 1}
    local = local(now, zone)
    hour = div(local.hour, hours) * hours
    current = DateTime.add(now, -(local.minute * 60 + local.second + (local.hour - hour) * 3600))
    current = %{current | microsecond: {0, 6}}

    for back <- (count - 1)..0//-1, do: DateTime.add(current, -back * hours * 3600)
  end

  defp local(at, zone) do
    case DateTime.shift_zone(at, zone) do
      {:ok, local} -> local
      {:error, _zone} -> at
    end
  end

  ## The cards waiting

  @doc """
  The first three cards of the reader's deck on Decisions that every number of waiting cards counts
  (`MishkaAutomation.Decisions.Audience.open_cards/0`), in its order, how many wait in all
  and the soonest end of the ones that have one, of every card waiting and not only the three
  shown (`MishkaAutomation.Run.List.cards/3` on the deck, as the Runs page's tile reads it), and
  where they come from (`:runs` and `:outside` of that read):
  `%{count:, soonest_until:, runs:, outside:, cards: [%{id:, title:, from:, until:}]}`. Two queries, and
  one for the people when an agent's card is among the three (`MishkaAutomationWeb.Decisions.Asker`).
  """
  @spec waiting(map()) ::
          {:ok,
           %{
             count: non_neg_integer(),
             soonest_until: DateTime.t() | nil,
             runs: non_neg_integer(),
             outside: non_neg_integer(),
             cards: [map()]
           }}
          | {:error, term()}
  def waiting(user) do
    opts = Reads.reader(user)
    {count, deck} = user |> RunList.cards(:deck_waiting) |> Map.pop!(:waiting)

    Wait
    |> Ash.Query.for_read(:deck_waiting, %{}, opts)
    |> Ash.Query.filter(^Audience.open_cards())
    |> Ash.read(opts ++ [page: [limit: @waiting]])
    |> case do
      {:ok, %{results: cards}} ->
        people = cards |> Enum.map(&Asker.acts_as/1) |> People.by_id(user)
        shown = Enum.map(cards, &(&1 |> Asker.named(people) |> card()))
        {:ok, Map.merge(deck, %{count: count, cards: shown})}

      {:error, error} ->
        {:error, error}
    end
  end

  defp card(card) do
    decision = card.decision || %{}

    %{
      id: card.id,
      title: card.title || gettext("A decision"),
      from: Asker.text(card) || from(decision),
      until: card.until
    }
  end

  defp from(decision) do
    [decision["workflow_name"], decision["project_name"]]
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> Enum.join(" · ")
  end

  ## The lanes

  @doc """
  The first six rows of the Workflows list for `user`, in its own order (failing, waiting for a
  person, running, then the newest), each with what a lane of the Overview shows (`lane_loads/1`):
  one read and one for each relationship, seven queries.
  """
  @spec lanes(map()) :: {:ok, [struct()]} | {:error, term()}
  def lanes(user) do
    opts = Reads.reader(user)

    Workflow
    |> Ash.Query.for_read(RunList.read(user, :lanes), %{}, opts)
    |> Ash.Query.unset([:sort, :load])
    |> Ash.Query.load(lane_loads(user))
    |> Ash.Query.filter(state != :archived)
    |> Ash.Query.sort(urgency: :asc, inserted_at: :desc, id: :asc)
    |> Ash.Query.limit(@lanes)
    |> Ash.read(opts ++ [page: false])
  end

  @doc """
  What a lane loads, of what a row of the Workflows list loads (`Lanes.loads/0`): its state, how it
  starts, its steps, its share that finished well, its newest run and its last 20, what it waits
  for (`MishkaAutomation.Engine.Needs`), what one costs, its project, and who paused it (by name in one site, as the list names them);
  a master on All sites also its site.
  """
  @spec lane_loads(map()) :: list()
  def lane_loads(user) do
    [
      :shown_state,
      :trigger,
      :start_count,
      :step_count,
      :well_share,
      :run_costs,
      :runs_today,
      project: [:name],
      latest_run: [:current_step_name],
      recent_runs: [:state, :asked, :warned]
    ] ++ lane_people(user) ++ WorkflowNeeds.needs_shown()
  end

  defp lane_people(%{site_id: nil}), do: [:site, paused_by: [:email, :name]]
  defp lane_people(_one_site), do: [:paused_by_text]

  @doc """
  The drop the ledger records for the first lane when it is failing: the newest level that
  workflow dropped by itself (nobody made it) since its failing began, or nil. One read of the
  ledger (`MishkaAutomation.LevelChange`'s `:ledger`, as Autonomy levels reads it), none when no
  lane fails.
  """
  @spec drop(map(), [map()]) :: {:ok, struct() | nil} | {:error, term()}
  def drop(user, [%{shown_state: :failing} = first | _rest]) do
    case failed_runs(first) do
      [] -> {:ok, nil}
      runs -> ledger_drop(user, first.id, List.last(runs).inserted_at)
    end
  end

  def drop(_user, _lanes), do: {:ok, nil}

  defp ledger_drop(user, workflow_id, since) do
    opts = Reads.reader(user)
    args = %{kind: :dropped, alone: true, since: since}

    LevelChange
    |> Ash.Query.for_read(Scope.action(user, :ledger), args, opts)
    |> Ash.Query.filter(workflow_id == ^workflow_id)
    |> Ash.Query.limit(1)
    |> Ash.read_one(opts)
  end

  @doc """
  The line under a failing workflow in the floor: when its failing began, in its site's time zone
  ("18:38" today, "yesterday at 18:38" or the day before that), where the newest run stopped,
  from the last 20 runs its lane loads, and the level it dropped by itself since, when `drop/2`
  found one.
  """
  @spec failing_line(map(), struct() | nil, DateTime.t()) :: String.t()
  def failing_line(workflow, drop \\ nil, now \\ DateTime.utc_now()) do
    failed = failed_runs(workflow)
    step = WorkflowParts.step_name(workflow.latest_run)
    zone = RunList.zone(workflow.site_id)

    line =
      case failed do
        [] ->
          gettext("Its newest run stopped at \"{$step}\".", step: step)

        [_one] = runs ->
          gettext("Failing since {$time}. Its newest run stopped at \"{$step}\".",
            time: since(List.last(runs), now, zone),
            step: step
          )

        runs ->
          gettext(
            "Failing since {$time}. {$count} runs in a row failed, the newest at \"{$step}\".",
            time: since(List.last(runs), now, zone),
            count: length(runs),
            step: step
          )
      end

    Enum.join([line | dropped(drop)], " ")
  end

  defp failed_runs(workflow),
    do: workflow |> Map.get(:recent_runs, []) |> Enum.take_while(&(&1.state == :failed))

  defp dropped(%{from: from, level: level}) when is_integer(from) and is_integer(level),
    do: [
      gettext("It dropped from level {$from} to level {$to} by itself.", from: from, to: level)
    ]

  defp dropped(_drop), do: []

  defp since(%{inserted_at: %DateTime{} = at}, now, zone),
    do: Words.clock(at, now, zone)

  defp since(_run, _now, _zone), do: ""

  ## Trust

  @doc """
  The trust ladder's note: how many workflows ask to go up (Autonomy levels' requests) and how
  many dropped a level by themselves today, `by_checks` of them after failed checks. Two queries.
  """
  @spec trust(map(), DateTime.t()) ::
          {:ok,
           %{asks: non_neg_integer(), dropped: non_neg_integer(), by_checks: non_neg_integer()}}
          | {:error, term()}
  def trust(user, now \\ DateTime.utc_now()) do
    opts = Reads.reader(user)
    today = RunList.since("today", now, RunList.zone(user.site_id))

    Wait
    |> Ash.Query.for_read(Scope.action(user, :level_requests), %{}, opts)
    |> Ash.Query.unset([:sort])
    |> Ash.count(opts)
    |> case do
      {:ok, asks} ->
        counts = TrustPage.ledger_counts(user, today)

        {:ok,
         %{
           asks: asks,
           dropped: Map.get(counts, :dropped_alone, 0),
           by_checks: Map.get(counts, :dropped_by_checks, 0)
         }}

      {:error, error} ->
        {:error, error}
    end
  end
end
