# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Page do
  @moduledoc """
  What Trust and budgets (#37) reads, and its words: the ladder (how many workflows stand on each
  level), the requests to go up with their gate, and the ledger. Every read is the person's own,
  so a site admin reads their site and a master on All sites reads every site (the `:master_`
  twins, `MishkaAutomation.Scope.action/2`).

  ## Queries

    * `ladder/1`: one aggregate read of the workflows (four counts by level, archived ones left out).
    * `ledger_counts/2`: one aggregate read of the ledger (each kind, and the raises and the drops
      by themselves since `since`).
    * `requests/1`: the open requests (one read) with their workflows' evidence and projects
      (two more), and their sites for a master on All sites.
    * `ledger/3`: one page of the ledger, with who and the workflow's name.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.{LevelChange, People, Scope, Wait, Workflow}
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.Decisions.Parts, as: DecisionParts
  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.Helpers
  alias MishkaAutomationWeb.Workflow.Tabs.Trust, as: TrustTab
  alias MishkaCmsCore.Runtime.States.SiteState

  @per 8

  @doc "How many ledger entries a page of the ledger shows."
  @spec per() :: pos_integer()
  def per, do: @per

  @doc "The four levels' names, as the ladder names them."
  @spec level_name(1..4) :: String.t()
  def level_name(1), do: gettext("Assist")
  def level_name(2), do: gettext("Supervised")
  def level_name(3), do: gettext("Trusted")
  def level_name(4), do: gettext("Autonomous")

  @doc "What a level does, under its name on the ladder."
  @spec level_text(1..4) :: String.t()
  def level_text(2),
    do: gettext("Reads and changes it can undo run. Outside or permanent actions wait.")

  def level_text(level), do: Design.level(level).text

  ## Reads

  @doc """
  How many workflows `user` reads stand on each level, archived ones left out: `%{1 => 212, …}`.
  One aggregate read.
  """
  @spec ladder(map()) :: %{pos_integer() => non_neg_integer()}
  def ladder(user) do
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
      {:ok, counts} -> Map.new(1..4, &{&1, counts[&1] || 0})
      {:error, _error} -> Map.new(1..4, &{&1, 0})
    end
  end

  @doc """
  The ledger's counts for `user`: `all`, `raised`, `dropped`, `refused`, and `raised_since` and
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
    |> Ash.aggregate(aggregates, opts)
    |> case do
      {:ok, counts} -> Map.new(counts, fn {key, count} -> {key, count || 0} end)
      {:error, _error} -> %{}
    end
  end

  @doc "The first day of this month, in UTC: where \"this month\" starts."
  @spec month_start(DateTime.t()) :: DateTime.t()
  def month_start(now \\ DateTime.utc_now()),
    do: DateTime.new!(Date.beginning_of_month(DateTime.to_date(now)), ~T[00:00:00])

  @doc """
  The open requests to go up `user` may read, the oldest first, each turned into what the page
  draws (`request/2`).
  """
  @spec requests(map(), DateTime.t()) :: [map()]
  def requests(user, now \\ DateTime.utc_now()) do
    opts = Reads.reader(user)
    loads = [workflow: [:evidence, project: [:name]]] ++ site_load(user)

    Wait
    |> Ash.Query.for_read(Scope.action(user, :level_requests), %{}, opts)
    |> Ash.Query.load(loads)
    |> Ash.read(opts)
    |> case do
      {:ok, cards} -> for card <- cards, card.workflow, do: request(card, now)
      {:error, _error} -> []
    end
  end

  @doc """
  `limit` entries of the ledger `user` reads (a page, `per/0`, by default) from `offset`:
  `%{entries: [...], more?: true}`, kept by `kind` and found by the words of `q`, each turned into
  what the page draws (`entry/3`).
  """
  @spec ledger(map(), map(), non_neg_integer(), pos_integer()) ::
          %{entries: [map()], more?: boolean()}
  def ledger(user, args, offset, limit \\ @per) do
    now = DateTime.utc_now()
    %{entries: entries, more?: more?} = ledger_records(user, args, offset, limit)
    %{entries: Enum.map(entries, &entry(&1, user, now)), more?: more?}
  end

  @doc """
  The ledger entries of `ledger/4` as records, with the workflow's name, who (`by_text`, as the
  reader may see them) and, for a master on All sites, the site loaded: what the ledger's file
  writes (`MishkaAutomation.Trust.LedgerFile`).
  """
  @spec ledger_records(map(), map(), non_neg_integer(), pos_integer()) ::
          %{entries: [struct()], more?: boolean()}
  def ledger_records(user, args, offset, limit) do
    opts = Reads.reader(user)
    loads = [workflow: [:name]] ++ person_load(user) ++ site_load(user)

    LevelChange
    |> Ash.Query.for_read(Scope.action(user, :ledger), args, opts)
    |> Ash.Query.load(loads)
    |> Ash.read(opts ++ [page: [limit: limit, offset: offset]])
    |> case do
      {:ok, %{results: entries, more?: more?}} -> %{entries: named(entries, user), more?: more?}
      {:error, _error} -> %{entries: [], more?: false}
    end
  end

  @doc "The ledger entry `id` as `user` reads it, turned into what the page draws; nil when not found."
  @spec ledger_entry(map(), String.t()) :: map() | nil
  def ledger_entry(user, id) when is_binary(id) do
    opts = Reads.reader(user)

    LevelChange
    |> Ash.Query.for_read(Scope.action(user, :ledger), %{}, opts)
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.load([workflow: [:name]] ++ person_load(user) ++ site_load(user))
    |> Ash.read_one(opts)
    |> case do
      {:ok, %{} = found} -> [found] |> named(user) |> hd() |> entry(user)
      _none -> nil
    end
  end

  def ledger_entry(_user, _id), do: nil

  @doc ~s(Whose spend the budgets show: "Site · shop" for one site, "Every site" for a master on All sites.)
  @spec site_label(map()) :: String.t()
  def site_label(%{site_id: nil}), do: gettext("Every site")

  def site_label(%{site_id: site_id}) do
    case SiteState.get(site_id) do
      {:ok, %{name: name}} -> gettext("Site · %{name}", name: name)
      _missing -> gettext("This site")
    end
  end

  defp site_load(%{site_id: nil}), do: [:site]
  defp site_load(_user), do: []

  defp person_load(%{site_id: nil}), do: [by: [:email, :name]]
  defp person_load(_user), do: [:by_text]

  defp named(entries, %{site_id: nil} = user) do
    names = People.names(entries, :by, user)
    Enum.zip_with(entries, names, &Map.put(&1, :by_text, &2))
  end

  defp named(entries, _user), do: entries

  ## A request

  @doc """
  What the page draws of one open request: the workflow, the move, who asked and when, and its
  gate's eight lines (`lines/1`) with how many are on record.
  """
  @spec request(map(), DateTime.t()) :: map()
  def request(card, now \\ DateTime.utc_now()) do
    decision = card.decision || %{}
    workflow = card.workflow
    recorded = decision["evidence"] || %{}
    rule = Trust.rule(card.site_id)
    on = Trust.on_record(workflow.evidence, recorded, rule)
    count = Enum.count(Trust.lines(), &on[&1])
    numbers = Trust.numbers(workflow.evidence)
    from = decision["from"] || workflow.level
    to = decision["to"] || from + 1

    %{
      id: card.id,
      card: card,
      workflow_id: workflow.id,
      name: workflow.name,
      site: Helpers.site_name(card),
      sub:
        gettext("%{project} · %{runs} runs at this level",
          project: (workflow.project && workflow.project.name) || gettext("No project"),
          runs: numbers.runs
        ),
      from: from,
      to: to,
      on: count,
      full?: count == length(Trust.lines()),
      pct: round(count / length(Trust.lines()) * 100),
      asked_by: decision["asked_by"] || gettext("someone"),
      asked: DecisionParts.ago(card.inserted_at, now),
      until: Trust.until(recorded),
      runs: numbers.runs,
      lines: lines(%{evidence: workflow.evidence, recorded: recorded, on: on, to: to, rule: rule})
    }
  end

  defp lines(%{recorded: recorded, on: on} = request) do
    for line <- Trust.lines() do
      %{
        key: line,
        name: Trust.name(line),
        asks: asks(line),
        on?: on[line],
        measured?: line not in Trust.person_lines(),
        entry: recorded[line],
        text: line_text(line, on[line], request)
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

  def asks("runs"),
    do: gettext("Enough runs, over enough days, from more than one person or source.")

  def asks("silent"), do: gettext("A missing proof must count as unknown and stop the run.")
  def asks("undo"), do: gettext("A way back that someone has really tried since the last change.")
  def asks("remain"), do: gettext("What still asks a person at the new level.")

  def asks("expiry"),
    do: gettext("A date when the raise ends. A gate without a date cannot open.")

  defp line_text("cases", _on?, %{evidence: evidence, rule: rule}) do
    numbers = Trust.numbers(evidence)

    gettext(
      "The last %{clean} runs in a row finished well, of %{need} needed. %{approved} cards approved as they were, %{changes} sent back and %{rejected} rejected in 30 days.",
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
      "%{runs} runs at this level, of %{need} needed, over %{days} days, %{from}. %{failed} failed in the last %{week} days.",
      runs: numbers.runs,
      need: rule.runs,
      days: numbers.days,
      from: ngettext("from 1 person", "from %{count} people", numbers.people),
      failed: numbers.failed_week,
      week: rule.days
    )
  end

  defp line_text("remain", _on?, %{to: to}),
    do: gettext("At level %{n}: %{rule}", n: to, rule: Design.level(min(to, 4)).text)

  defp line_text("expiry", false, _request),
    do: gettext("Not set. A gate without a date cannot open.")

  defp line_text(_line, false, _request), do: gettext("Not on record yet.")
  defp line_text(line, true, %{recorded: recorded}), do: recorded[line]["text"]

  @doc ~s(The day a raise ends, as the gate's button says it: "12 Feb".)
  @spec day(DateTime.t() | nil) :: String.t()
  def day(nil), do: ""
  def day(at), do: Calendar.strftime(at, "%-d %b")

  ## The ledger

  @doc """
  What the page draws of one ledger entry for its reader `user`: the circle (the level it went to,
  or "no"), its tone, what happened, why and by whom for its row
  (`MishkaAutomationWeb.Workflow.Tabs.Trust.entry_note/2`), who alone (`by`) and the reason alone
  (`reason`) for its drawer, when, and the evidence kept with it. An entry `user` made is "You",
  "By you…".
  """
  @spec entry(map(), map(), DateTime.t()) :: map()
  def entry(entry, user, now \\ DateTime.utc_now()) do
    name = (entry.workflow && entry.workflow.name) || gettext("A workflow")
    me = user && user.id

    %{
      id: entry.id,
      workflow_id: entry.workflow_id,
      kind: entry.kind,
      alone?: entry.kind == :dropped and is_nil(entry.by_id),
      to: if(entry.kind == :refused, do: gettext("no"), else: to_string(entry.level)),
      tone: entry_tone(entry.kind),
      what: what(entry, name),
      why: why(entry, me),
      by: by(entry, me),
      reason: reason(entry),
      at: at(entry.inserted_at, now),
      site: Helpers.site_name(entry),
      evidence: kept(entry.evidence)
    }
  end

  defp entry_tone(:raised), do: :ok
  defp entry_tone(:dropped), do: :danger
  defp entry_tone(_refused), do: :mute

  defp what(%{kind: :refused, level: level}, name),
    do: gettext("%{name} asked for %{n}, refused", name: name, n: level)

  defp what(%{kind: :undone, from: level, level: level}, name),
    do: gettext("%{name}: the refusal was taken back", name: name)

  defp what(%{kind: :undone, from: from}, name),
    do: gettext("%{name}: the raise to %{n} was taken back", name: name, n: from)

  defp what(%{kind: :raised, from: from, level: level}, name),
    do: gettext("%{name} raised %{from} to %{to}", name: name, from: from, to: level)

  defp what(%{from: from, level: level}, name),
    do: gettext("%{name} dropped %{from} to %{to}", name: name, from: from, to: level)

  defp why(%{kind: :dropped, by_id: nil, reason: reason}, _me) when reason in [nil, ""],
    do: gettext("By itself.")

  defp why(entry, me), do: TrustTab.entry_note(entry, me)

  defp by(%{by_id: nil}, _me), do: gettext("The engine")
  defp by(%{by_id: id}, id), do: gettext("You")
  defp by(%{by_text: text}, _me) when is_binary(text), do: text
  defp by(_entry, _me), do: gettext("someone")

  defp reason(%{kind: :undone}),
    do: gettext("The answer was taken back right after it was given.")

  defp reason(%{kind: :raised, reason: reason} = entry) do
    approved =
      case entry.evidence do
        %{"clean" => clean} when is_integer(clean) ->
          gettext("Approved after %{n} clean runs.", n: clean)

        _none ->
          gettext("Approved with the gate on record.")
      end

    case reason do
      reason when reason in [nil, ""] -> approved
      reason -> gettext("%{approved} %{reason}", approved: approved, reason: reason)
    end
  end

  defp reason(%{kind: :dropped, by_id: nil, reason: reason}) when reason in [nil, ""],
    do: gettext("By itself.")

  defp reason(%{reason: reason}) when reason in [nil, ""], do: gettext("No reason was given.")
  defp reason(%{reason: reason}), do: reason

  defp at(at, now) do
    case Date.compare(DateTime.to_date(at), DateTime.to_date(now)) do
      :eq -> gettext("today %{time}", time: Calendar.strftime(at, "%H:%M"))
      _other -> Calendar.strftime(at, "%-d %b")
    end
  end

  defp kept(%{"on_record" => on} = evidence) do
    numbers = Trust.numbers(evidence)

    gettext(
      "%{on} of 8 lines on record. %{runs} runs at that level, the last %{clean} in a row finished well.",
      on: on,
      runs: numbers.runs,
      clean: numbers.clean
    )
  end

  defp kept(_evidence), do: gettext("No evidence was kept with it.")
end
