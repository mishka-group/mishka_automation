# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Trust do
  @moduledoc """
  The rule a workflow's level is earned by (#37, #56), read from its `evidence`
  (`MishkaAutomation.Resources.Fragments.WorkflowTrust`).

  ## The rule for the next level, and the drop

  30 runs at this level, spread over at least 3 days, the last 20 in a row finished well, and no
  run failed in the last 7 days (`rule/1`; the days are `window_days`). A run counts when it finished or
  failed; a cancelled run or a sandbox run counts for neither side and never breaks the row. The row
  is what earns a workflow more freedom, so only runs that really went well are in it: a failed run
  breaks it, and so does a run that finished with a warning, as one does that went on over a check. `may_ask/1`
  says whether a workflow may ask to go up: below level 4, live (not a draft, paused, archived or
  failing), with no request open, and the rule held. A level drops one by itself after 3 runs in
  a row ended failed at it (`drop_after`; `MishkaAutomation.Resources.Actions.DropAfterFailures`), or after
  its checks held 3 in a row (`drop_checks`; `MishkaAutomation.Resources.Actions.DropAfterChecks`).
  A request nobody answered closes by itself after 30 days (`request_days`).

  Each site sets them in the Autonomy levels plugin's settings (Settings, Plugins,
  `automation.plugin.mishka_automation_trust`: `runs`, `clean`, `drop`, `drop_checks`, `spread_days`,
  `window_days`, `request_days` and `checks_2` to `checks_4`, a master's on All sites holding for
  every site that set none, `MishkaAutomation.Settings.StandIns`); the runs in a row are never
  more than the runs. What a site did not set is the developer's default (`defaults/0`), and the
  evidence counts the failed runs of the site's `window_days`
  (`MishkaAutomation.Resources.Calculations.Evidence`):

      config :mishka_automation, MishkaAutomation.Workflow.Trust,
        runs: 30, in_a_row: 20, drop_after: 3, drop_checks: 3, spread_days: 3, window_days: 7, request_days: 30,
        checks: %{2 => ["scope"], 3 => ["scope", "failures", "undo"]}

  A workflow may have its own rule (`trust_rule`, `MishkaAutomation.Workflow.TrustRule`): four of the
  numbers, `runs`, `in_a_row`, `drop_after` and `drop_checks`, which win over its site's, easier or stricter,
  whatever the site sets later. Whatever reads the rule for one workflow reads `rule_of/1`; the days and
  the checks a person writes down are always the site's. An own rule changes only when a workflow may ask
  and when it drops, never what a level lets a step do, who may raise, or how long a raise lasts.

  ## The gate

  A gate has eight lines (`lines/0`). Three are measured (`measured/2`): "Good and bad cases
  seen" (the last 20 runs in a row finished well), "Representative runs" (30 runs at this level
  over at least 3 days, and none failed in 7 days) and "Approvals that remain" (always: what still
  asks a person at the new level is the engine's rule). The other five a person puts on record
  on the request (`person_lines/0`, kept in the card's `evidence`); an expiry date that has
  passed is not on record.

  A move needs the measured lines and the person lines the site asks for at its level
  (`required_lines/2`, the rule's `checks`): by default "scope" to go to level 2, "scope",
  "failures" and "undo" to level 3, and all five to level 4. A raise always ends: on the expiry
  line's day when it is on record, else three months ahead (`raise_until/1`).

  ## Raise anyway

  A master (`MishkaCmsCore.Accounts.AdminSite.master?/1`, an acting master too) and the site's
  owner (all of Automation) may raise a workflow even when a line the move needs is not on
  record, by giving why (`anyway`, `raiser?/1`, `raise_check/3`). The ledger keeps the
  raise with that reason (`MishkaAutomation.LevelChange`'s `anyway`) and the missing lines
  (`evidence["missing"]`). Everyone else, a publisher with a ceiling among them, needs every line.
  They do it on a request's answer, or straight from the workflow's Trust tab
  (`MishkaAutomation.Workflow.Page.RaiseForm`), one level at a time and always with an end day.
  A workflow that is failing now is raised by nobody (`failing_text/0`).

  ## Who may raise

  A master, and a person of the site holding all of Automation (`admin:dashboard:automation:*`,
  the site's owner), raise any workflow to any level (`raiser?/1`). A publisher of a workflow's
  project raises it only up to the level the owner gave them in their role ("May raise a workflow
  up to", `MishkaAutomation.ProjectMember`'s `raise_to`): `ceiling/2`. `MishkaAutomation.Workflow`'s
  `:raise_level` policy and the level card's answer (`MishkaAutomation.Decisions.Audience`, a
  member's `raise_to` reaching the level asked; `may_raise/3` words a refusal) hold to it, and a request to go up is sent only to someone who may raise it that far
  (`raisers/3`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Workflow.TrustRule
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @lines ~w(scope failures cases runs silent undo remain expiry)
  @person_lines ~w(scope failures silent undo expiry)
  @measured_lines ~w(cases runs remain)
  @checks %{2 => ~w(scope), 3 => ~w(scope failures undo), 4 => @person_lines}
  @rule [
    runs: 30,
    in_a_row: 20,
    drop_after: 3,
    drop_checks: 3,
    spread_days: 3,
    window_days: 7,
    request_days: 30,
    checks: @checks
  ]
  @plugin "mishka_automation_trust"
  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  @doc "The id the Autonomy levels' settings are kept and shown under: `\"mishka_automation_trust\"`."
  @spec plugin() :: String.t()
  def plugin, do: @plugin

  @doc """
  The Autonomy levels' own settings, as their page (Settings, Plugins) shows and saves them for a
  site, each a keyword list of `MishkaAutomation.Settings.PluginSettings.Field`'s keys, its
  default the developer's (`defaults/0`): what `rule/1` reads back.
  """
  @spec settings() :: [keyword()]
  def settings do
    defaults = defaults()

    [
      [
        name: "runs",
        type: :number,
        label: gettext("Runs at its level before it may ask to go up"),
        unit: gettext("runs"),
        default: defaults.runs,
        min: 5,
        max: 500,
        span: 2
      ],
      [
        name: "clean",
        type: :number,
        label: gettext("Of them, the last ones that must finish well in a row"),
        note:
          gettext(
            "Never more than the runs above. A run that finished with a warning breaks the row."
          ),
        unit: gettext("runs in a row"),
        default: defaults.in_a_row,
        min: 1,
        max: 500,
        span: 2
      ],
      [
        name: "drop_checks",
        type: :number,
        label: gettext("Drop a level after checks held"),
        note:
          gettext("A check with no answer holds a run too. A finding you know about does not."),
        unit: gettext("runs in a row"),
        default: defaults.drop_checks,
        min: 1,
        max: 20,
        span: 2
      ],
      [
        name: "drop",
        type: :number,
        label: gettext("Drop a level after"),
        note: gettext("A cancelled run counts for neither side."),
        unit: gettext("failed runs in a row"),
        default: defaults.drop_after,
        min: 1,
        max: 20,
        span: 2
      ],
      [
        name: "spread_days",
        type: :number,
        label: gettext("The runs at its level spread over at least"),
        note: gettext("A cancelled run counts for neither side and never breaks the row."),
        unit: gettext("days"),
        default: defaults.spread_days,
        min: 1,
        max: 60,
        span: 2
      ],
      [
        name: "window_days",
        type: :number,
        label: gettext("No run may have failed in the last"),
        note: gettext("A failed run in this many days keeps it from asking to go up."),
        unit: gettext("days"),
        default: defaults.window_days,
        min: 1,
        max: 60,
        span: 2
      ],
      [
        name: "request_days",
        type: :number,
        label: gettext("A request to go up nobody answers closes after"),
        unit: gettext("days"),
        default: defaults.request_days,
        min: 1,
        max: 365,
        span: 2
      ]
    ] ++ check_settings(defaults)
  end

  defp check_settings(defaults) do
    for level <- 2..4 do
      [
        name: "checks_#{level}",
        type: :select,
        label: gettext("A person checks before level {$n}", n: level),
        options: check_options(),
        default: check_value(defaults.checks[level]),
        span: 2
      ]
    end
  end

  @doc """
  What in the settings `kept` (every key of `settings/0`) does not fit together, a sentence by its name:
  more runs in a row than runs, which a workflow's own rule refuses too
  (`MishkaAutomation.Workflow.TrustRule`).

      iex> MishkaAutomation.Workflow.Trust.refused(%{"runs" => 40, "clean" => 40})
      %{}
  """
  @spec refused(map()) :: %{String.t() => String.t()}
  def refused(%{"runs" => runs, "clean" => row}) when row > runs,
    do: %{"clean" => TrustRule.row_over_runs()}

  def refused(_fits), do: %{}

  @doc """
  The counts a site that set none follows: built in, then the application's config (see the
  moduledoc).
  """
  @spec defaults() :: %{
          runs: pos_integer(),
          in_a_row: pos_integer(),
          drop_after: pos_integer(),
          drop_checks: pos_integer(),
          spread_days: pos_integer(),
          window_days: pos_integer(),
          request_days: pos_integer(),
          checks: %{pos_integer() => [String.t()]}
        }
  def defaults do
    config = Application.get_env(:mishka_automation, __MODULE__, [])
    checks = Map.merge(@checks, Map.new(Keyword.get(config, :checks, %{})))

    @rule
    |> Keyword.merge(config)
    |> Keyword.take([
      :runs,
      :in_a_row,
      :drop_after,
      :drop_checks,
      :spread_days,
      :window_days,
      :request_days
    ])
    |> Map.new()
    |> Map.put(:checks, Map.new(checks, fn {level, lines} -> {level, ordered(lines)} end))
  end

  @doc """
  The rule on `site_id` (nil: All sites'): runs at this level, runs in a row, days without a
  failed run (`days`, the site's `window_days`), the failed runs in a row that drop a level (`drop_after`), the runs in a row its checks held that do (`drop_checks`), the days the runs must
  spread over (`spread_days`), the days a request stays open (`request_days`) and the person
  lines each level asks for (`checks`, `%{2 => [...], 3 => [...], 4 => [...]}`), each as the site
  set it in the Autonomy levels plugin's settings, else `defaults/0` (see the moduledoc).
  """
  @spec rule(String.t() | nil) :: %{
          runs: pos_integer(),
          in_a_row: pos_integer(),
          days: pos_integer(),
          drop_after: pos_integer(),
          drop_checks: pos_integer(),
          spread_days: pos_integer(),
          request_days: pos_integer(),
          checks: %{pos_integer() => [String.t()]}
        }
  def rule(site_id) do
    set = StandIns.plugin_saved(@plugin, site_id)
    defaults = defaults()
    runs = whole(set["runs"], defaults.runs)

    %{
      runs: runs,
      in_a_row: min(whole(set["clean"], defaults.in_a_row), runs),
      days: whole(set["window_days"], defaults.window_days),
      drop_after: whole(set["drop"], defaults.drop_after),
      drop_checks: whole(set["drop_checks"], defaults.drop_checks),
      spread_days: whole(set["spread_days"], defaults.spread_days),
      request_days: whole(set["request_days"], defaults.request_days),
      checks: Map.new(2..4, &{&1, checked(set["checks_#{&1}"], defaults.checks[&1])})
    }
  end

  @doc """
  The rule `workflow` goes by: its site's (`rule/1`) with the numbers of its own rule over it when it has one
  (`trust_rule`). A workflow read without its `trust_rule` is refused, never answered with the site's.
  """
  @spec rule_of(%{
          :site_id => String.t() | nil,
          :trust_rule => map() | nil,
          optional(atom()) => term()
        }) :: map()
  def rule_of(%{site_id: site_id, trust_rule: nil}), do: rule(site_id)

  def rule_of(%{site_id: site_id, trust_rule: own}) when is_map(own) and not is_struct(own) do
    Map.merge(
      rule(site_id),
      Map.new(TrustRule.numbers(), &{&1, Map.fetch!(own, Atom.to_string(&1))})
    )
  end

  @doc "The four numbers of `rule` a workflow may have as its own, as it keeps them (`MishkaAutomation.Workflow.TrustRule`)."
  @spec own(map()) :: %{String.t() => pos_integer()}
  def own(rule), do: Map.new(TrustRule.numbers(), &{Atom.to_string(&1), Map.fetch!(rule, &1)})

  @doc """
  The own numbers of `rule` that are easier than `than`'s: fewer runs or runs in a row before it may ask,
  more runs before it drops.

      iex> site = %{runs: 30, in_a_row: 20, drop_after: 3, drop_checks: 3}
      iex> MishkaAutomation.Workflow.Trust.looser(%{site | runs: 8, drop_after: 1}, site)
      [:runs]
  """
  @spec looser(map(), map()) :: [atom()]
  def looser(rule, than),
    do: Enum.filter(TrustRule.numbers(), &looser?(&1, Map.fetch!(rule, &1), Map.fetch!(than, &1)))

  defp looser?(name, number, than) when name in [:runs, :in_a_row], do: number < than
  defp looser?(_drops, number, than), do: number > than

  defp checked(value, default) when is_binary(value) do
    case value |> String.split(",", trim: true) |> ordered() do
      [] -> default
      lines -> lines
    end
  end

  defp checked(_value, default), do: default

  defp ordered(lines), do: Enum.filter(@person_lines, &(&1 in List.wrap(lines)))

  @doc """
  The choices of the person lines a level asks for, as the Autonomy levels settings offer them
  (`checks_2` to `checks_4`): `{label, value}`, the value the lines joined by commas.
  """
  @spec check_options() :: [{String.t(), String.t()}]
  def check_options do
    [
      {gettext("What it may touch"), "scope"},
      {gettext("What it may touch and what can go wrong"), "scope,failures"},
      {gettext("What it may touch, what can go wrong and a tested undo"), "scope,failures,undo"},
      {gettext("The same, and whether a check can fail silently"), "scope,failures,silent,undo"},
      {gettext("All five, with an end date"), Enum.join(@person_lines, ",")}
    ]
  end

  @doc "The settings value of the person lines `lines` (`check_options/0`)."
  @spec check_value([String.t()]) :: String.t()
  def check_value(lines), do: lines |> ordered() |> Enum.join(",")

  @doc """
  The lines of the gate a move to `to_level` needs on record under `rule` (`rule/1`): the
  measured ones and the person lines the site asks for at that level, in the gate's order.
  """
  @spec required_lines(map(), pos_integer()) :: [String.t()]
  def required_lines(rule, to_level) do
    asked = Map.get(rule.checks, to_level, @person_lines)
    Enum.filter(@lines, &(&1 in @measured_lines or &1 in asked))
  end

  defp whole(value, _default) when is_integer(value) and value > 0, do: value

  defp whole(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {number, ""} when number > 0 -> number
      _other -> default
    end
  end

  defp whole(_value, default), do: default

  @doc """
  When "this month" began for `site_id` at `now`, in UTC: the midnight of the first day of the
  site's calendar month in its time zone (`MishkaAutomation.SiteClock`;
  All sites' for nil). The month numbers of Trust and budgets count from it.
  """
  @spec month_start(String.t() | nil, DateTime.t()) :: DateTime.t()
  def month_start(site_id, now \\ DateTime.utc_now()),
    do: MishkaAutomation.SiteClock.month_start(site_id, now)

  @doc "The latest day a raise made at `now` may end: three months ahead."
  @spec latest_end(DateTime.t()) :: DateTime.t()
  def latest_end(now), do: now |> DateTime.shift(month: 3) |> DateTime.add(1, :day)

  @doc """
  How long, in seconds, the person who answered a request to go up may take the answer back
  (`MishkaAutomation.Wait :undo_level_answer`): the toast's Undo shows for less, so a slow press
  still lands.
  """
  @spec undo_seconds() :: pos_integer()
  def undo_seconds, do: 30

  @doc """
  How long, in milliseconds, the toast of an answer to a request to go up stays with its Undo:
  the whole of `undo_seconds/0` but its last two seconds, so a press near its end still lands.
  """
  @spec undo_toast_ms() :: pos_integer()
  def undo_toast_ms, do: (undo_seconds() - 2) * 1000

  @doc "The eight lines of the gate, in their order."
  @spec lines() :: [String.t()]
  def lines, do: @lines

  @doc "The name of a line of the gate."
  @spec name(String.t()) :: String.t()
  def name("scope"), do: gettext("Scope, and what stays out")
  def name("failures"), do: gettext("Failure modes, and how each is caught")
  def name("cases"), do: gettext("Good and bad cases seen")
  def name("runs"), do: gettext("Representative runs")
  def name("silent"), do: gettext("Can a check fail silently?")
  def name("undo"), do: gettext("A tested undo")
  def name("remain"), do: gettext("Approvals that remain")
  def name("expiry"), do: gettext("Expiry date")

  @doc """
  What `lines` (keys of the gate, `lines/0`) still miss, in one sentence a person can act on: each
  line by its name, a measured one said to come from the workflow's runs and a person's one to be
  put on record. "Still missing: Representative runs (counted from its runs) and A tested undo (to
  put on record)."
  """
  @spec missing_text([String.t()]) :: String.t()
  def missing_text(lines) do
    named =
      Enum.map(lines, fn line ->
        case line in @person_lines do
          true -> gettext("{$line} (to put on record)", line: name(line))
          false -> gettext("{$line} (counted from its runs)", line: name(line))
        end
      end)

    gettext("Still missing: {$lines}.", lines: joined(named))
  end

  @doc """
  Why a level card's Approve cannot be pressed yet, said on the button and beside it: the person
  lines still missing, each by its name, to add. "Add "Scope, and what stays out" to approve."
  When a measured line is missing too, which no one adds by hand: "Approve waits on
  Representative runs."
  """
  @spec approve_text([String.t()]) :: String.t()
  def approve_text(lines) do
    case Enum.reject(lines, &(&1 in @person_lines)) do
      [] ->
        gettext("Add {$lines} to approve.",
          lines: lines |> Enum.map(&~s("#{name(&1)}")) |> joined()
        )

      _measured ->
        gettext("Approve waits on {$lines}.", lines: lines |> Enum.map(&name/1) |> joined())
    end
  end

  defp joined([one]), do: one

  defp joined(many) do
    {head, [last]} = Enum.split(many, -1)
    gettext("{$head} and {$last}", head: Enum.join(head, ", "), last: last)
  end

  @doc "The lines a person puts on record; the others are measured."
  @spec person_lines() :: [String.t()]
  def person_lines, do: @person_lines

  @doc "Why a workflow that is failing now is not raised, whoever asks and with whatever reason."
  @spec failing_text() :: String.t()
  def failing_text, do: gettext("It is failing now. Fix it first.")

  @doc """
  Whether `workflow` (its `evidence`, `shown_state` and `open_request_id` loaded) may ask to go up by its
  rule (`rule_of/1`):
  `:ok`, or why not (`:top`, `:draft`, `:paused`, `:archived`, `:failing`, `:asked`, `:runs`,
  `:spread` (the runs spread over fewer days than the rule's `spread_days`), `:in_a_row`,
  `:failed`).
  """
  @spec may_ask(map()) :: :ok | {:error, atom()}
  def may_ask(%{level: 4}), do: {:error, :top}
  def may_ask(%{state: :draft}), do: {:error, :draft}
  def may_ask(%{state: :paused}), do: {:error, :paused}
  def may_ask(%{state: :archived}), do: {:error, :archived}
  def may_ask(%{shown_state: :failing}), do: {:error, :failing}
  def may_ask(%{open_request_id: id}) when is_binary(id), do: {:error, :asked}

  def may_ask(%{evidence: evidence} = workflow) do
    numbers = numbers(evidence)
    rule = rule_of(workflow)

    cond do
      numbers.runs < rule.runs -> {:error, :runs}
      numbers.days < rule.spread_days -> {:error, :spread}
      numbers.clean < rule.in_a_row -> {:error, :in_a_row}
      numbers.failed_week > 0 -> {:error, :failed}
      true -> :ok
    end
  end

  @doc """
  The numbers of `evidence` with every key there, `0` for none: `runs`, `clean`, `days`, `people`,
  `sources`, `failed_week`, `approved`, `changes`, `rejected`, `streak`; and the newest run
  at this level that broke the row, `nil` for none: `bad_number`, `bad_state` (`"failed"` or
  `"warned"`), `bad_at`.
  """
  @spec numbers(map() | nil) :: %{atom() => non_neg_integer() | String.t() | nil}
  def numbers(evidence) do
    evidence = evidence || %{}

    counts =
      for key <-
            ~w(runs clean days people sources failed_week approved changes rejected streak)a,
          into: %{},
          do: {key, value(evidence, key) || 0}

    for key <- ~w(bad_number bad_state bad_at)a, into: counts, do: {key, value(evidence, key)}
  end

  defp value(evidence, key), do: evidence[Atom.to_string(key)] || evidence[key]

  @doc """
  The measured lines of the gate, on record or not, from the workflow's `evidence` and its
  site's `rule` (`rule/1`).
  """
  @spec measured(map() | nil, map()) :: %{String.t() => boolean()}
  def measured(evidence, rule) do
    numbers = numbers(evidence)

    %{
      "cases" => numbers.clean >= rule.in_a_row,
      "runs" =>
        numbers.runs >= rule.runs and numbers.days >= rule.spread_days and
          numbers.failed_week == 0,
      "remain" => true
    }
  end

  @doc """
  Each line of the gate, on record or not: the measured ones from `evidence`, a person's from the
  card's `recorded` lines (`%{"scope" => %{"text" => …}, …}`), under the site's `rule`. The
  expiry line is on record only while its day (`until`) is still to come.
  """
  @spec on_record(map() | nil, map() | nil, map()) :: %{String.t() => boolean()}
  def on_record(evidence, recorded, rule) do
    recorded = recorded || %{}
    now = DateTime.utc_now()
    people = Map.new(@person_lines, &{&1, recorded?(&1, recorded, now)})

    Map.merge(people, measured(evidence, rule))
  end

  defp recorded?("expiry", recorded, now) do
    case until(recorded) do
      %DateTime{} = until -> DateTime.after?(until, now)
      nil -> false
    end
  end

  defp recorded?(line, recorded, _now),
    do: match?(%{"text" => text} when is_binary(text) and text != "", recorded[line])

  @doc "The lines of all eight not on record yet under the site's `rule`, in the gate's order."
  @spec missing(map() | nil, map() | nil, map()) :: [String.t()]
  def missing(evidence, recorded, rule) do
    on = on_record(evidence, recorded, rule)
    Enum.reject(@lines, &on[&1])
  end

  @doc """
  The lines a move to `to_level` needs (`required_lines/2`) that are not on record yet under the
  site's `rule`, in the gate's order: `[]` when the request may be approved.
  """
  @spec missing(map() | nil, map() | nil, map(), pos_integer()) :: [String.t()]
  def missing(evidence, recorded, rule, to_level) do
    on = on_record(evidence, recorded, rule)
    Enum.reject(required_lines(rule, to_level), &on[&1])
  end

  @doc """
  When a raise approved at `now` with the card's `recorded` lines ends: the expiry line's day when
  it is on record (still to come), else three months ahead.
  """
  @spec raise_until(map() | nil, DateTime.t()) :: DateTime.t()
  def raise_until(recorded, now \\ DateTime.utc_now()) do
    case until(recorded) do
      %DateTime{} = until -> if(DateTime.after?(until, now), do: until, else: default_end(now))
      nil -> default_end(now)
    end
  end

  defp default_end(now), do: DateTime.shift(now, month: 3)

  @doc "When the raise of a request ends: its expiry line's day, nil before it is set."
  @spec until(map() | nil) :: DateTime.t() | nil
  def until(%{"expiry" => %{"until" => until}}) when is_binary(until) do
    case DateTime.from_iso8601(until) do
      {:ok, at, _offset} -> at
      _bad -> nil
    end
  end

  def until(_recorded), do: nil

  @doc """
  What the ledger keeps of the evidence when a request is decided: the measured numbers and the
  lines that were on record under the site's `rule`, with what each said.
  """
  @spec snapshot(map() | nil, map() | nil, map()) :: map()
  def snapshot(evidence, recorded, rule) do
    on = on_record(evidence, recorded, rule)

    evidence
    |> numbers()
    |> Map.new(fn {key, value} -> {Atom.to_string(key), value} end)
    |> Map.put("on_record", Enum.count(@lines, &on[&1]))
    |> Map.put("lines", Map.take(recorded || %{}, @person_lines))
  end

  @doc "Who may raise `workflow` one level (`raisers/3`): no role in a project raises the one a bot runs as."
  @spec raisers_of(map()) :: [map()]
  def raisers_of(%{site_id: site_id, level: level, bot_id: bot_id}) when is_binary(bot_id),
    do: raisers(site_id, nil, level + 1)

  def raisers_of(%{site_id: site_id, level: level, project_id: project_id}),
    do: raisers(site_id, project_id, level + 1)

  @doc """
  The people of `site_id` who may raise a workflow of `project_id` to `level`, by email: its users
  holding all of Automation (the site's owners), then the publishers of the project whose
  ceiling reaches `level`, then the masters. Each carries how far they may raise in its metadata
  (`:raise_to`, 4 for an owner and a master). With no project, the owners and the masters. Read
  with no actor: who may raise is the rule, not the reader's. Two queries; the database keeps
  only those people, so a site of thousands of users reads its few raisers.
  """
  @spec raisers(String.t(), String.t() | nil, pos_integer()) :: [map()]
  def raisers(site_id, project_id \\ nil, level \\ 4) do
    capped = capped(site_id, project_id, level)
    capped_ids = Map.keys(capped)
    covering = covering(@all)

    MishkaCmsCore.Accounts.User
    |> Ash.Query.filter(
      is_nil(site_id) or
        (site_id == ^site_id and
           (id in ^capped_ids or exists(permissions, name in ^covering)))
    )
    |> Ash.Query.load(permissions: [:name])
    |> Ash.read!(authorize?: false, tenant: nil)
    |> Enum.flat_map(&raising(&1, capped))
    |> Enum.sort_by(&{order(&1), to_string(&1.email)})
  end

  # The permission names that hold any of `names`: each one and every wildcard above it
  # (`admin:dashboard:automation:*`, `admin:dashboard:*`, `admin:*`, `*`), as the CMS's checks
  # read them (`MishkaCmsCore.Accounts.Checks.AccessPermissions.covers?/2`).
  defp covering(names) do
    for name <- names,
        parts = String.split(name, ":"),
        taken <- 0..(length(parts) - 1),
        candidate = wildcard(Enum.take(parts, taken)),
        Enum.any?(names, &AccessPermissions.covers?(candidate, &1)),
        uniq: true,
        do: candidate
  end

  defp wildcard([]), do: "*"
  defp wildcard(parts), do: Enum.join(parts, ":") <> ":*"

  defp capped(_site_id, nil, _level), do: %{}

  defp capped(site_id, project_id, level) do
    MishkaAutomation.ProjectMember
    |> Ash.Query.filter(project_id == ^project_id and raise_to >= ^level)
    |> Ash.Query.select([:user_id, :raise_to])
    |> Ash.read!(authorize?: false, tenant: site_id)
    |> Map.new(&{&1.user_id, &1.raise_to})
  end

  defp raising(person, capped) do
    case raiser?(person) do
      true -> [Ash.Resource.put_metadata(person, :raise_to, 4)]
      false -> raising_capped(person, capped[person.id])
    end
  end

  defp raising_capped(_person, nil), do: []
  defp raising_capped(person, to), do: [Ash.Resource.put_metadata(person, :raise_to, to)]

  defp order(%{site_id: nil}), do: 2

  defp order(person) do
    case raiser?(person) do
      true -> 0
      false -> 1
    end
  end

  @doc """
  How far `person` may raise `workflow` (its `site_id` and `project_id`, or a level card's
  `site_id` and `workflow_id`): 4 for a master and the
  site's owner, the ceiling of their role in the workflow's project (`raise_to`), else 0: they
  cannot raise it. One query for a person who is neither.
  """
  @spec ceiling(map() | nil, map()) :: 0..4
  def ceiling(person, workflow) do
    case raiser?(person) do
      true -> 4
      false -> member_ceiling(person, workflow)
    end
  end

  # No role in a project reaches the workflow a bot runs as.
  defp member_ceiling(_person, %{bot_id: bot_id}) when is_binary(bot_id), do: 0

  defp member_ceiling(%{id: id}, %{site_id: site_id, project_id: project_id})
       when is_binary(id) and is_binary(project_id) do
    MishkaAutomation.ProjectMember
    |> Ash.Query.filter(user_id == ^id and project_id == ^project_id)
    |> Ash.Query.select([:raise_to])
    |> Ash.read_one(authorize?: false, tenant: site_id)
    |> case do
      {:ok, %{raise_to: to}} when is_integer(to) -> to
      _none -> 0
    end
  end

  defp member_ceiling(%{id: id}, %{site_id: site_id, workflow_id: workflow_id})
       when is_binary(id) and is_binary(workflow_id) do
    MishkaAutomation.ProjectMember
    |> Ash.Query.filter(
      user_id == ^id and exists(project.workflows, id == ^workflow_id and is_nil(bot_id))
    )
    |> Ash.Query.select([:raise_to])
    |> Ash.read_one(authorize?: false, tenant: site_id)
    |> case do
      {:ok, %{raise_to: to}} when is_integer(to) -> to
      _none -> 0
    end
  end

  defp member_ceiling(_person, _workflow), do: 0

  @doc """
  Why `person` may not raise `workflow` to `level`, as a sentence, or `:ok` when they may
  (`ceiling/2`).
  """
  @spec may_raise(map() | nil, map(), pos_integer()) :: :ok | {:error, String.t()}
  def may_raise(person, workflow, level) do
    case ceiling(person, workflow) do
      to when to >= level ->
        :ok

      0 ->
        {:error, gettext("Only a person who may raise levels answers a request to go up.")}

      to ->
        {:error,
         gettext("You may raise a workflow up to level {$to}. This request asks for level {$n}.",
           to: to,
           n: level
         )}
    end
  end

  @doc """
  The open request `id` as `actor` reads it on Trust and budgets: through the Wait's
  `:level_requests` (`:master_level_requests` for a master on All sites), so a request of a
  project the person may not see, or one answered already, is not found.
  """
  @spec request(String.t() | nil, map()) :: {:ok, map()} | {:error, term()}
  def request(id, actor) when is_binary(id) and is_map(actor) do
    opts = [actor: actor, tenant: actor.site_id]

    MishkaAutomation.Wait
    |> Ash.Query.for_read(MishkaAutomation.Scope.action(actor, :level_requests), %{}, opts)
    |> Ash.Query.filter(id == ^id)
    |> Ash.read_one(opts)
    |> case do
      {:ok, %{} = card} -> {:ok, card}
      _gone -> {:error, %{message: gettext("This request is answered already.")}}
    end
  end

  def request(_id, _actor),
    do: {:error, %{message: gettext("This request is answered already.")}}

  @doc """
  Whether a raise with the lines `missing` (`missing/4`) goes ahead for `person`, who gave the
  reason `anyway` (nil or blank: none): `:ok` with nothing missing, `{:anyway, reason}` when a
  person who may raise anyway gave a reason, else `{:error, sentence}`.
  """
  @spec raise_check([String.t()], String.t() | nil, map() | nil) ::
          :ok | {:anyway, String.t()} | {:error, String.t()}
  def raise_check([], _anyway, _person), do: :ok

  def raise_check(missing, anyway, person) do
    reason = if is_binary(anyway), do: String.trim(anyway), else: ""

    cond do
      reason != "" and raiser?(person) ->
        {:anyway, reason}

      reason != "" ->
        {:error,
         gettext("Only a master or the site's owner may raise a workflow before its rule is met.")}

      true ->
        {:error,
         gettext("It cannot go up yet. Still missing: {$lines}.",
           lines: Enum.map_join(missing, ", ", &name/1)
         )}
    end
  end

  @doc """
  Whether `person` may raise a level: a master (`MishkaCmsCore.Accounts.AdminSite.master?/1`,
  a master acting in a picked site too) or a holder of all of Automation.
  """
  @spec raiser?(map() | nil) :: boolean()
  def raiser?(%{id: id} = person) when is_binary(id),
    do:
      MishkaCmsCore.Accounts.AdminSite.master?(person) or
        AccessPermissions.match?(person, %{}, permissions: @all)

  def raiser?(_person), do: false
end
