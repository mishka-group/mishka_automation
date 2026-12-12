# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Page do
  @moduledoc """
  What the Trust page (#168) reads for its head, and its words: how many workflows stand on each
  level (`ladder/1`), how many ask to go up (`request_count/1`), the level names and what each
  level lets a workflow do (`level_text/1`, true to the engine's gate,
  `MishkaAutomation.Trust.Gate`), and the gate lines a request's "Show details" lists
  (`gate_lines/1`). Every read is the person's own, so a site admin reads their site and a master
  on All sites reads every site (the `:master_` twins, `MishkaAutomation.Scope.action/2`).

  The tables of the page (Requests, History, Never allowed) read their own rows, page by page
  (`MishkaAutomation.Resources.Fragments.LevelRequestTable`,
  `MishkaAutomation.Resources.Fragments.LevelChangeTable`, `MishkaAutomation.BlockRule`).

  ## Queries

    * `head/2`: three aggregate reads, whatever the sites hold: `ladder/1` (the workflows, four
      counts by level, archived ones left out), the open requests (all of them, and by the level
      each moves from) and the history (`history_counts/3`: each kind, this month's raises, drops
      by themselves and refusals, and the raises, drops and refusals of each of the last 30 days
      in the reader's site zone). A failed read is answered as an error, never raised, so the
      page's head shows Try again.
    * `standing/2`: where the open requests stand, read from their workflows' evidence, not the
      numbers kept when they were asked: ready, needs checks, needs runs
      (`MishkaAutomation.Trust.Checklist.group/1`), and those that close by themselves within
      `MishkaAutomation.Trust.Checklist.closing_days/0` days. Two queries: the cards, then their
      workflows with what the gate measures.
    * `ledger_counts/2`: one aggregate read of the history (each kind, and the raises and the
      drops by themselves since `since`), for the Overview's note.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.{LevelChange, Scope, Wait, Workflow}
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Trust.Checklist
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.Design

  @doc "The four levels' names."
  @spec level_name(1..4) :: String.t()
  def level_name(1), do: gettext("Assist")
  def level_name(2), do: gettext("Supervised")
  def level_name(3), do: gettext("Trusted")
  def level_name(4), do: gettext("Autonomous")

  @doc """
  What a level lets a workflow do, as the engine's gate does it (`MishkaAutomation.Trust.Gate`):
  at level 3 an outside or permanent step still waits for a person, until a plugin can say how
  sure a step is.
  """
  @spec level_text(1..4) :: String.t()
  def level_text(1), do: gettext("Every step that reads or changes something waits for a person.")

  def level_text(2),
    do:
      gettext("Reads and changes it can undo run. Outside or permanent steps wait for a person.")

  def level_text(3),
    do:
      gettext(
        "Reads and changes it can undo run. Outside or permanent steps wait for a person until a confidence plugin can answer for them."
      )

  def level_text(4),
    do:
      gettext(
        "Every step runs on its own and is reported after. Risk classes still wait for a person."
      )

  ## Reads

  @doc """
  The page's head for `user` at `now`: `%{ladder: %{1 => 212, …}, asking: 349, moves: %{1 => 73,
  2 => 197, 3 => 79}, history: history_counts/3}`. Three queries; `{:error, error}` when one
  fails.
  """
  @spec head(map(), DateTime.t()) :: {:ok, map()} | {:error, term()}
  def head(user, now \\ DateTime.utc_now()) do
    with {:ok, ladder} <- read_ladder(user),
         {:ok, requests} <- read_requests(user),
         {:ok, history} <- history_counts(user, now) do
      {:ok, %{ladder: ladder, asking: requests.all, moves: requests.moves, history: history}}
    end
  end

  @doc """
  How many workflows `user` reads stand on each level, archived ones left out: `%{1 => 212, …}`.
  One aggregate read; raises when it fails (`head/1` does not).
  """
  @spec ladder(map()) :: %{pos_integer() => non_neg_integer()}
  def ladder(user) do
    {:ok, ladder} = read_ladder(user)
    ladder
  end

  defp read_ladder(user) do
    opts = Reads.reader(user)

    aggregates =
      for level <- 1..4 do
        query = Ash.Query.filter(Workflow, level == ^level and state != :archived)
        {level, :count, query: query}
      end

    Workflow
    |> Ash.Query.for_read(RunList.read(user, :lanes), %{}, opts)
    |> Ash.Query.unset([:load])
    |> Ash.aggregate(aggregates, opts)
    |> case do
      {:ok, counts} -> {:ok, Map.new(1..4, &{&1, counts[&1] || 0})}
      {:error, error} -> {:error, error}
    end
  end

  @doc "How many open requests to go up `user` may read. One count; 0 when it fails."
  @spec request_count(map()) :: non_neg_integer()
  def request_count(user) do
    case read_request_count(user) do
      {:ok, count} -> count
      {:error, _error} -> 0
    end
  end

  defp read_requests(user) do
    opts = Reads.reader(user)

    moves =
      for from <- 1..3,
          do:
            {from, :count,
             query: Ash.Query.filter(Wait, fragment("(? ->> 'from')::int", decision) == ^from)}

    Wait
    |> Ash.Query.for_read(Scope.action(user, :level_requests), %{}, opts)
    |> Ash.Query.unset([:sort])
    |> Ash.aggregate([{:all, :count, query: Ash.Query.new(Wait)} | moves], opts)
    |> case do
      {:ok, counts} ->
        {:ok, %{all: counts[:all] || 0, moves: Map.new(1..3, &{&1, counts[&1] || 0})}}

      {:error, error} ->
        {:error, error}
    end
  end

  @doc """
  Where the open requests `user` reads stand at `now`: `%{all:, ready:, checks:, runs:,
  closing:}`, from their workflows' evidence (see the moduledoc). Two queries.
  """
  @spec standing(map(), DateTime.t()) :: {:ok, map()} | {:error, term()}
  def standing(user, now \\ DateTime.utc_now()) do
    opts = Reads.reader(user)
    soon = DateTime.add(now, Checklist.closing_days(), :day)

    Wait
    |> Ash.Query.for_read(Scope.action(user, :request_rows), %{}, opts)
    |> Ash.read(opts)
    |> case do
      {:ok, cards} ->
        groups = Enum.frequencies_by(cards, &Checklist.request_group/1)

        {:ok,
         %{
           all: length(cards),
           ready: Map.get(groups, :ready, 0),
           checks: Map.get(groups, :checks, 0),
           runs: Map.get(groups, :runs, 0),
           closing: Enum.count(cards, &closing?(&1, soon))
         }}

      {:error, error} ->
        {:error, error}
    end
  end

  defp closing?(%{until: %DateTime{} = until}, soon), do: DateTime.compare(until, soon) != :gt
  defp closing?(_card, _soon), do: false

  @doc """
  The history `user` reads, counted at `now` in one aggregate read: `counts` (`all`, every entry
  but the level a workflow was made at; each kind: `raised`, `dropped`, `refused`, `undone`,
  `closed`, `expired`; and since the month began in the reader's site zone: `raised_month`,
  `dropped_alone_month`, the drops nobody made, and `refused_month`), and `days`, the last 30 days
  of the site's zone, the oldest first, each `%{day: ~D[…], raised:, dropped:, refused:}`.
  """
  @spec history_counts(map(), DateTime.t()) :: {:ok, map()} | {:error, term()}
  def history_counts(user, now \\ DateTime.utc_now()) do
    opts = Reads.reader(user)
    zone = RunList.zone(user.site_id)
    month = Trust.month_start(user.site_id, now)
    days = days(now, zone)

    LevelChange
    |> Ash.Query.for_read(Scope.action(user, :ledger), %{}, opts)
    |> Ash.aggregate(kind_counts(month) ++ day_counts(days), opts)
    |> case do
      {:ok, counts} -> {:ok, history(counts, days)}
      {:error, error} -> {:error, error}
    end
  end

  @kinds ~w(raised dropped refused undone closed expired)a
  @day_kinds ~w(raised dropped refused)a
  @day_names Map.new(
               for(day <- 0..29, kind <- @day_kinds, do: {{day, kind}, :"day_#{day}_#{kind}"})
             )

  defp kind_counts(month) do
    [
      {:all, :count, query: Ash.Query.filter(LevelChange, kind != :created)},
      {:raised_month, :count,
       query: Ash.Query.filter(LevelChange, kind == :raised and inserted_at >= ^month)},
      {:dropped_alone_month, :count,
       query:
         Ash.Query.filter(
           LevelChange,
           kind == :dropped and is_nil(by_id) and inserted_at >= ^month
         )},
      {:refused_month, :count,
       query: Ash.Query.filter(LevelChange, kind == :refused and inserted_at >= ^month)}
    ] ++
      for kind <- @kinds,
          do: {kind, :count, query: Ash.Query.filter(LevelChange, kind == ^kind)}
  end

  defp day_counts(days) do
    for {%{from: from, to: to}, index} <- Enum.with_index(days), kind <- @day_kinds do
      query =
        Ash.Query.filter(
          LevelChange,
          kind == ^kind and inserted_at >= ^from and inserted_at < ^to
        )

      {day_name(index, kind), :count, query: query}
    end
  end

  defp day_name(index, kind), do: Map.fetch!(@day_names, {index, kind})

  defp history(counts, days) do
    keys = [:all, :raised_month, :dropped_alone_month, :refused_month | @kinds]

    %{
      counts: Map.new(keys, &{&1, counts[&1] || 0}),
      days: for({day, index} <- Enum.with_index(days), do: day(counts, day, index))
    }
  end

  defp day(counts, day, index) do
    for kind <- @day_kinds,
        into: %{day: day.day},
        do: {kind, counts[day_name(index, kind)] || 0}
  end

  # The last 30 days of `zone`, the oldest first: each its date and its start and end in UTC.
  defp days(now, zone) do
    today = RunList.since("today", now, zone)

    starts =
      for back <- 29..-1//-1 do
        noon = DateTime.add(today, 43_200 - back * 86_400)
        RunList.since("today", noon, zone)
      end

    starts
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [from, to] -> %{day: local_day(from, zone), from: from, to: to} end)
  end

  defp local_day(at, zone) do
    case DateTime.shift_zone(at, zone) do
      {:ok, local} -> DateTime.to_date(local)
      {:error, _unknown_zone} -> DateTime.to_date(at)
    end
  end

  defp read_request_count(user) do
    opts = Reads.reader(user)

    Wait
    |> Ash.Query.for_read(Scope.action(user, :level_requests), %{}, opts)
    |> Ash.Query.unset([:sort])
    |> Ash.count(opts)
  end

  @doc """
  The history's counts for `user`: `all`, `raised`, `dropped`, `refused`, and `raised_since` and
  `dropped_alone` (drops nobody made) since `since`. One aggregate read.
  """
  @spec ledger_counts(map(), DateTime.t()) :: %{atom() => non_neg_integer()}
  def ledger_counts(user, since) do
    opts = Reads.reader(user)

    aggregates = [
      {:all, :count, query: Ash.Query.new(LevelChange)},
      {:raised, :count, query: Ash.Query.filter(LevelChange, kind == :raised)},
      {:dropped, :count, query: Ash.Query.filter(LevelChange, kind == :dropped)},
      {:refused, :count, query: Ash.Query.filter(LevelChange, kind == :refused)},
      {:raised_since, :count,
       query: Ash.Query.filter(LevelChange, kind == :raised and inserted_at >= ^since)},
      {:dropped_alone, :count,
       query:
         Ash.Query.filter(
           LevelChange,
           kind == :dropped and is_nil(by_id) and inserted_at >= ^since
         )}
    ]

    LevelChange
    |> Ash.Query.for_read(Scope.action(user, :ledger), %{}, opts)
    |> Ash.aggregate!(aggregates, opts)
    |> Map.new(fn {key, count} -> {key, count || 0} end)
  end

  ## A request's details

  @doc """
  Every line of a request's gate, for its "Show details": `key`, `name`, `asks` (what the gate
  asks), `on?`, `measured?` (from its runs, not put on record by hand) and `text` (what is there
  now). `card` is the level card with its workflow's `evidence` loaded.
  """
  @spec gate_lines(map()) :: [map()]
  def gate_lines(card) do
    decision = card.decision || %{}
    workflow = card.workflow
    recorded = decision["evidence"] || %{}
    rule = Trust.rule(card.site_id)
    on = Trust.on_record(workflow.evidence, recorded, rule)
    to = decision["to"] || workflow.level + 1
    request = %{evidence: workflow.evidence, recorded: recorded, rule: rule, to: to}

    for line <- Trust.lines() do
      %{
        key: line,
        name: Trust.name(line),
        asks: asks(line),
        on?: on[line] == true,
        measured?: line not in Trust.person_lines(),
        text: line_text(line, on[line] == true, request)
      }
    end
  end

  @doc "What the gate asks for one of its lines."
  @spec asks(String.t()) :: String.t()
  def asks("scope"), do: gettext("What it may touch, and a clear list of what it never touches.")

  def asks("failures"),
    do:
      gettext(
        "The known ways it can go wrong, each with the check or the person that catches it."
      )

  def asks("cases"), do: gettext("How many results a person approved, sent back or found wrong.")

  def asks("runs"), do: gettext("Enough runs that finished, over enough days.")

  def asks("silent"), do: gettext("A missing proof must count as unknown and stop the run.")
  def asks("undo"), do: gettext("A way back that someone has really tried since the last change.")
  def asks("remain"), do: gettext("What still asks a person at the new level.")

  def asks("expiry"),
    do: gettext("A date when the raise ends. A gate without a date cannot open.")

  defp line_text("cases", _on?, %{evidence: evidence, rule: rule}) do
    numbers = Trust.numbers(evidence)

    gettext(
      "The last %{clean} runs in a row finished well (needs %{need}). %{approved} cards approved as they were, %{changes} sent back and %{rejected} rejected in 30 days.",
      clean: numbers.clean,
      need: rule.in_a_row,
      approved: numbers.approved,
      changes: numbers.changes,
      rejected: numbers.rejected
    )
  end

  defp line_text("runs", _on?, %{evidence: evidence, rule: rule}) do
    numbers = Trust.numbers(evidence)

    gettext(
      "%{runs} runs at this level (needs %{need}), over %{days} days. %{failed} failed in the last %{week} days.",
      runs: numbers.runs,
      need: rule.runs,
      days: numbers.days,
      failed: numbers.failed_week,
      week: rule.days
    )
  end

  defp line_text("remain", _on?, %{to: to}),
    do: gettext("At level %{n}: %{rule}", n: to, rule: level_text(min(to, 4)))

  defp line_text("expiry", false, _request),
    do: gettext("Not set. A gate without a date cannot open.")

  defp line_text(_line, false, _request), do: gettext("Not on record yet.")
  defp line_text(line, true, %{recorded: recorded}), do: recorded[line]["text"]

  @doc ~s(The day a raise ends, as the Raise button says it: "12 Feb".)
  @spec day(DateTime.t() | nil) :: String.t()
  def day(nil), do: ""
  def day(at), do: Calendar.strftime(at, "%-d %b")

  @doc """
  A level's rule in a few words (`MishkaAutomationWeb.Design.level/1`); level 3 says what the
  engine does today: it asks before outside actions until a plugin can say how sure a step is.
  """
  @spec level_rule(1..4) :: String.t()
  def level_rule(3), do: gettext("Asks when unsure; for now, before outside actions")
  def level_rule(level), do: Design.level(level).rule
end
