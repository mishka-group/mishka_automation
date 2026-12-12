# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Trust do
  @moduledoc """
  The rule a workflow's level is earned by (#37, #56), read from its `evidence`
  (`MishkaAutomation.Resources.Fragments.WorkflowTrust`).

  ## The rule for the next level, and the drop

  30 runs at this level, the last 20 in a row finished well, and no run failed in the last
  7 days (`rule/1`). `may_ask/1` says whether a workflow may ask to go up: below level 4, live
  (not a draft, paused, archived or failing), with no request open, and the rule held. A level
  drops one by itself after 3 runs in a row ended failed at it (`drop_after`, a cancelled run
  counts for neither side; `MishkaAutomation.Resources.Actions.DropAfterFailures`).

  Each site sets the three counts in the Autonomy levels plugin's settings (Settings, Plugins,
  `automation.plugin.mishka_automation_trust`: `runs`, `clean` and `drop`, a master's on All
  sites holding for every site that set none, `MishkaAutomation.Settings.StandIns`); the runs in
  a row are never more than the runs. What a site did not set is the developer's default
  (`defaults/0`), and the week is what the evidence reads:

      config :mishka_automation, MishkaAutomation.Workflow.Trust, runs: 30, in_a_row: 20, drop_after: 3

  ## The gate

  A request is raised only with its eight lines on record (`lines/0`). Three are measured
  (`measured/1`): "Good and bad cases seen" (the last 20 runs in a row finished well),
  "Representative runs" (30 runs at this level and none failed in 7 days) and "Approvals that
  remain" (always: what still asks a person at the new level is the engine's rule). The other five
  a person puts on record on the request (`person_lines/0`, kept in the card's `evidence`),
  the expiry date among them, which a raise cannot open without.

  ## Who may raise

  A master, and a person of the site holding all of Automation (`admin:dashboard:automation:*`,
  the site's owner), raise any workflow to any level (`raiser?/1`). A publisher of a workflow's
  project raises it only up to the level the owner gave them in their role ("May raise a workflow
  up to", `MishkaAutomation.ProjectMember`'s `raise_to`): `ceiling/2`. `MishkaAutomation.Workflow`'s
  `:raise_level` policy and the level card's answer (`MishkaAutomation.Resources.Validations.MayAnswer`)
  hold to it, and a request to go up is sent only to someone who may raise it that far
  (`raisers/3`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Settings.StandIns
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @rule [runs: 30, in_a_row: 20, drop_after: 3]
  @plugin "mishka_automation_trust"
  @days 7
  @lines ~w(scope failures cases runs silent undo remain expiry)
  @person_lines ~w(scope failures silent undo expiry)
  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  @doc "The days the rule looks back for a failed run."
  @spec days() :: pos_integer()
  def days, do: @days

  @doc """
  The counts a site that set none follows: built in, then the application's config (see the
  moduledoc).
  """
  @spec defaults() :: %{runs: pos_integer(), in_a_row: pos_integer(), drop_after: pos_integer()}
  def defaults do
    @rule
    |> Keyword.merge(Application.get_env(:mishka_automation, __MODULE__, []))
    |> Keyword.take([:runs, :in_a_row, :drop_after])
    |> Map.new()
  end

  @doc """
  The rule on `site_id` (nil: All sites'): runs at this level, runs in a row, days without a
  failed run, and the failed runs in a row that drop a level (`drop_after`), each as the site set
  it in the Autonomy levels plugin's settings, else `defaults/0` (see the moduledoc).
  """
  @spec rule(String.t() | nil) :: %{
          runs: pos_integer(),
          in_a_row: pos_integer(),
          days: pos_integer(),
          drop_after: pos_integer()
        }
  def rule(site_id) do
    set = StandIns.plugin_saved(@plugin, site_id)
    defaults = defaults()
    runs = whole(set["runs"], defaults.runs)

    %{
      runs: runs,
      in_a_row: min(whole(set["clean"], defaults.in_a_row), runs),
      days: @days,
      drop_after: whole(set["drop"], defaults.drop_after)
    }
  end

  defp whole(value, _default) when is_integer(value) and value > 0, do: value

  defp whole(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {number, ""} when number > 0 -> number
      _other -> default
    end
  end

  defp whole(_value, default), do: default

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

  @doc "The lines a person puts on record; the others are measured."
  @spec person_lines() :: [String.t()]
  def person_lines, do: @person_lines

  @doc """
  Whether `workflow` (its `evidence`, `shown_state` and `open_request_id` loaded) may ask to go up:
  `:ok`, or why not (`:top`, `:draft`, `:paused`, `:archived`, `:failing`, `:asked`, `:runs`,
  `:in_a_row`, `:failed`).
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
    rule = rule(Map.get(workflow, :site_id))

    cond do
      numbers.runs < rule.runs -> {:error, :runs}
      numbers.clean < rule.in_a_row -> {:error, :in_a_row}
      numbers.failed_week > 0 -> {:error, :failed}
      true -> :ok
    end
  end

  @doc """
  The numbers of `evidence` with every key there, `0` for none: `runs`, `clean`, `days`, `people`,
  `sources`, `failed_week`, `failed_steps_week`, `approved`, `changes`, `rejected`, `streak`; and
  the newest failed or cancelled run at this level, `nil` for none: `bad_number`, `bad_state`,
  `bad_at`.
  """
  @spec numbers(map() | nil) :: %{atom() => non_neg_integer() | String.t() | nil}
  def numbers(evidence) do
    evidence = evidence || %{}

    counts =
      for key <-
            ~w(runs clean days people sources failed_week failed_steps_week approved changes rejected streak)a,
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
      "runs" => numbers.runs >= rule.runs and numbers.failed_week == 0,
      "remain" => true
    }
  end

  @doc """
  Each line of the gate, on record or not: the measured ones from `evidence`, a person's from the
  card's `recorded` lines (`%{"scope" => %{"text" => …}, …}`), under the site's `rule`.
  """
  @spec on_record(map() | nil, map() | nil, map()) :: %{String.t() => boolean()}
  def on_record(evidence, recorded, rule) do
    recorded = recorded || %{}

    people =
      Map.new(@person_lines, &{&1, match?(%{"text" => text} when text != "", recorded[&1])})

    Map.merge(people, measured(evidence, rule))
  end

  @doc "The lines not on record yet under the site's `rule`, in the gate's order."
  @spec missing(map() | nil, map() | nil, map()) :: [String.t()]
  def missing(evidence, recorded, rule) do
    on = on_record(evidence, recorded, rule)
    Enum.reject(@lines, &on[&1])
  end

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

  @doc """
  The people of `site_id` who may raise a workflow of `project_id` to `level`, by email: its users
  holding all of Automation (the site's owners), then the publishers of the project whose
  ceiling reaches `level`, then the masters. Each carries how far they may raise in its metadata
  (`:raise_to`, 4 for an owner and a master). With no project, the owners and the masters. Read
  with no actor: who may raise is the rule, not the reader's. Two queries.
  """
  @spec raisers(String.t(), String.t() | nil, pos_integer()) :: [map()]
  def raisers(site_id, project_id \\ nil, level \\ 4) do
    capped = capped(site_id, project_id, level)

    MishkaCmsCore.Accounts.User
    |> Ash.Query.filter(site_id == ^site_id or is_nil(site_id))
    |> Ash.Query.load(permissions: [:name])
    |> Ash.read!(authorize?: false, tenant: nil)
    |> Enum.flat_map(&raising(&1, capped))
    |> Enum.sort_by(&{order(&1), to_string(&1.email)})
  end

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
    |> Ash.Query.filter(user_id == ^id and exists(project.workflows, id == ^workflow_id))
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
         gettext("You may raise a workflow up to level %{to}. This request asks for level %{n}.",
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

  @doc "Whether `person` may raise a level: a master or a holder of all of Automation."
  @spec raiser?(map() | nil) :: boolean()
  def raiser?(%{site_id: nil, id: id}) when is_binary(id), do: true
  def raiser?(%{id: _id} = person), do: AccessPermissions.match?(person, %{}, permissions: @all)
  def raiser?(_person), do: false
end
