# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Trust do
  @moduledoc """
  The rule a workflow's level is earned by (#37, #56), read from its `evidence`
  (`MishkaAutomation.Resources.Fragments.WorkflowTrust`).

  ## The rule for the next level

  30 runs at this level, the last 20 in a row finished well, and no run failed in the last
  7 days (`rule/0`). `may_ask/1` says whether a workflow may ask to go up: below level 4, live
  (not a draft, paused, archived or failing), with no request open, and the rule held.

  The two counts are a developer's option; the week is what the evidence reads:

      config :mishka_automation, MishkaAutomation.Workflow.Trust, runs: 30, in_a_row: 20

  ## The gate

  A request is raised only with its eight lines on record (`lines/0`). Three are measured
  (`measured/1`): "Good and bad cases seen" (the last 20 runs in a row finished well),
  "Representative runs" (30 runs at this level and none failed in 7 days) and "Approvals that
  remain" (always: what still asks a person at the new level is the engine's rule). The other five
  a person puts on record on the request (`person_lines/0`, kept in the card's `evidence`),
  the expiry date among them, which a raise cannot open without.

  ## Who may raise

  A master, and a person of the site holding all of Automation (`admin:dashboard:automation:*`,
  the site's owner), as `MishkaAutomation.Workflow`'s `:raise_level` policy says (`raisers/1`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @rule [runs: 30, in_a_row: 20]
  @days 7
  @lines ~w(scope failures cases runs silent undo remain expiry)
  @person_lines ~w(scope failures silent undo expiry)
  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  @doc """
  The rule for the next level: runs at this level, runs in a row (both from the application's
  config, see the moduledoc), days without a failed run.
  """
  @spec rule() :: %{runs: pos_integer(), in_a_row: pos_integer(), days: pos_integer()}
  def rule do
    @rule
    |> Keyword.merge(Application.get_env(:mishka_automation, __MODULE__, []))
    |> Keyword.take([:runs, :in_a_row])
    |> Map.new()
    |> Map.put(:days, @days)
  end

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

  def may_ask(%{evidence: evidence}) do
    numbers = numbers(evidence)
    rule = rule()

    cond do
      numbers.runs < rule.runs -> {:error, :runs}
      numbers.clean < rule.in_a_row -> {:error, :in_a_row}
      numbers.failed_week > 0 -> {:error, :failed}
      true -> :ok
    end
  end

  @doc """
  The numbers of `evidence` with every key there, `0` for none: `runs`, `clean`, `days`, `people`,
  `sources`, `failed_week`, `failed_steps_week`, `approved`, `changes`, `rejected`, `streak`.
  """
  @spec numbers(map() | nil) :: %{atom() => non_neg_integer()}
  def numbers(evidence) do
    evidence = evidence || %{}

    for key <-
          ~w(runs clean days people sources failed_week failed_steps_week approved changes rejected streak)a,
        into: %{},
        do: {key, evidence[Atom.to_string(key)] || evidence[key] || 0}
  end

  @doc "The measured lines of the gate, on record or not, from the workflow's `evidence`."
  @spec measured(map() | nil) :: %{String.t() => boolean()}
  def measured(evidence) do
    numbers = numbers(evidence)
    rule = rule()

    %{
      "cases" => numbers.clean >= rule.in_a_row,
      "runs" => numbers.runs >= rule.runs and numbers.failed_week == 0,
      "remain" => true
    }
  end

  @doc """
  Each line of the gate, on record or not: the measured ones from `evidence`, a person's from the
  card's `recorded` lines (`%{"scope" => %{"text" => …}, …}`).
  """
  @spec on_record(map() | nil, map() | nil) :: %{String.t() => boolean()}
  def on_record(evidence, recorded) do
    recorded = recorded || %{}

    people =
      Map.new(@person_lines, &{&1, match?(%{"text" => text} when text != "", recorded[&1])})

    Map.merge(people, measured(evidence))
  end

  @doc "The lines not on record yet, in the gate's order."
  @spec missing(map() | nil, map() | nil) :: [String.t()]
  def missing(evidence, recorded) do
    on = on_record(evidence, recorded)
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
  lines that were on record, with what each said.
  """
  @spec snapshot(map() | nil, map() | nil) :: map()
  def snapshot(evidence, recorded) do
    on = on_record(evidence, recorded)

    evidence
    |> numbers()
    |> Map.new(fn {key, value} -> {Atom.to_string(key), value} end)
    |> Map.put("on_record", Enum.count(@lines, &on[&1]))
    |> Map.put("lines", Map.take(recorded || %{}, @person_lines))
  end

  @doc """
  The people of `site_id` who may raise a level, by email: its users holding all of Automation
  (the site's owners), then the masters. Read with no actor: who may raise is the rule, not the
  reader's.
  """
  @spec raisers(String.t()) :: [map()]
  def raisers(site_id) do
    MishkaCmsCore.Accounts.User
    |> Ash.Query.filter(site_id == ^site_id or is_nil(site_id))
    |> Ash.Query.load(permissions: [:name])
    |> Ash.read!(authorize?: false, tenant: nil)
    |> Enum.filter(&(is_nil(&1.site_id) or AccessPermissions.match?(&1, %{}, permissions: @all)))
    |> Enum.sort_by(&{is_nil(&1.site_id), to_string(&1.email)})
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
