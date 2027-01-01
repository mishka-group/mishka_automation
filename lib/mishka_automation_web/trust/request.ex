# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Request do
  @moduledoc """
  One request to go up one level (a level card, `MishkaAutomation.Wait` with `purpose: :level`) as
  the Trust page draws it (#168): its row in Requests, its panel, and the workflow's Trust tab.
  Pure: it reads nothing, so a row and the panel say the same from the same card.

  `summary/1` takes the card with its `decision` and its `workflow` (its `name`, `level` and
  `evidence`, `MishkaAutomation.Resources.Fragments.WorkflowTrust`) and says:

    * what we measured, each with its target under the workflow's rule
      (`MishkaAutomation.Workflow.Trust.rule_of/1`; `own_rule?` when it is its own, not its site's): `runs` ("24 of 30", finished runs only), `days`
      (the days they spread over, `spread_days`), `in_a_row` ("18 of 20") and `failed` (failed runs
      in the site's window of days, none allowed);
    * the checklist: only the person lines this move needs (`MishkaAutomation.Trust.Checklist.required/2`),
      each on record or not (`MishkaAutomation.Workflow.Trust.on_record/3`: an end date already
      past is not), with what was recorded;
    * `missing`, the lines of the gate still not on record (`MishkaAutomation.Workflow.Trust.missing/4`),
      which the answer checks before it raises, `ends` (the day a raise approved now ends,
      `MishkaAutomation.Workflow.Trust.raise_until/2`) and `expires_at`, when the request expires
      unanswered;
    * its `status`: `:ready`, or the first thing it still needs (`{:runs, n}`, `{:days, n}`,
      `{:in_a_row, n}`, `{:failed, n}`, `{:checks, n}`).

  A request is `ready?` when nothing is `missing`, which is what the answer asks before it raises
  (`MishkaAutomation.Resources.Changes.LevelAnswered`); a master or the site's owner may still
  raise one that is not, with a reason (`MishkaAutomation.Workflow.Trust.raise_check/3`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Trust.Checklist
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.Helpers

  @typedoc "What one request says, see the moduledoc."
  @type t :: %{
          id: String.t(),
          workflow_id: String.t() | nil,
          site_id: String.t() | nil,
          site: String.t() | nil,
          name: String.t(),
          from: pos_integer(),
          to: pos_integer(),
          asked_by: String.t(),
          asked_at: DateTime.t() | nil,
          reason: String.t() | nil,
          numbers: map(),
          rule: map(),
          own_rule?: boolean(),
          runs: %{have: non_neg_integer(), need: pos_integer()},
          days: %{have: non_neg_integer(), need: pos_integer()},
          in_a_row: %{have: non_neg_integer(), need: pos_integer()},
          failed: non_neg_integer(),
          checks: [map()],
          checks_done: non_neg_integer(),
          until: DateTime.t() | nil,
          ends: DateTime.t(),
          expires_at: DateTime.t() | nil,
          missing: [String.t()],
          status: :ready | {atom(), pos_integer()},
          ready?: boolean()
        }

  @doc "What the level card `card` (its `decision` and `workflow` loaded) says, see the moduledoc."
  @spec summary(map()) :: t()
  def summary(card) do
    decision = card.decision || %{}
    workflow = Map.get(card, :workflow)
    rule = Trust.rule_of(workflow || %{site_id: card.site_id, trust_rule: nil})
    evidence = evidence(workflow)
    numbers = Trust.numbers(evidence)
    recorded = decision["evidence"] || %{}
    {from, to} = move(decision, workflow)
    on = Trust.on_record(evidence, recorded, rule)
    checks = checks(Checklist.required(rule, to), recorded, on)
    done = Enum.count(checks, & &1.done?)
    missing = Trust.missing(evidence, recorded, rule, to)
    status = Checklist.standing(evidence, recorded, rule, to)

    %{
      id: card.id,
      workflow_id: Map.get(card, :workflow_id),
      site_id: card.site_id,
      site: Helpers.site_name(card),
      name: name(workflow, decision),
      from: from,
      to: to,
      asked_by: asked_by(card) || gettext("Someone"),
      asked_at: Map.get(card, :inserted_at),
      reason: decision["prompt"],
      numbers: numbers,
      rule: rule,
      own_rule?: match?(%{trust_rule: %{}}, workflow),
      runs: %{have: numbers.runs, need: rule.runs},
      days: %{have: numbers.days, need: rule.spread_days},
      in_a_row: %{have: numbers.clean, need: rule.in_a_row},
      failed: numbers.failed_week,
      checks: checks,
      checks_done: done,
      until: Trust.until(recorded),
      ends: Trust.raise_until(recorded),
      expires_at: expires_at(card, decision),
      missing: missing,
      status: status,
      ready?: missing == []
    }
  end

  # Who asked as the reader may read them, which the page's reads load; else the name the card keeps.
  defp asked_by(%{asked_by_text: name}) when is_binary(name), do: name
  defp asked_by(%{decision: decision}), do: decision["asked_by"]

  defp evidence(%{evidence: evidence}), do: evidence
  defp evidence(_no_workflow), do: nil

  defp move(decision, workflow) do
    from = decision["from"] || level(workflow)
    {from, decision["to"] || from + 1}
  end

  defp level(%{level: level}) when is_integer(level), do: level
  defp level(_no_workflow), do: 1

  defp name(%{name: name}, _decision) when is_binary(name), do: name
  defp name(_workflow, %{"workflow_name" => name}) when is_binary(name), do: name
  defp name(_workflow, _decision), do: gettext("A workflow")

  defp checks(lines, recorded, on) do
    for line <- lines,
        do: %{
          key: line,
          name: Checklist.name(line),
          done?: on[line] == true,
          entry: recorded[line]
        }
  end

  defp expires_at(%{until: %DateTime{} = until}, _decision), do: until

  defp expires_at(_card, %{"expires_at" => at}) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, at, _offset} -> at
      _bad -> nil
    end
  end

  defp expires_at(_card, _decision), do: nil

  @doc ~s(The badge of a status: "Ready", "Needs 6 more runs", "Needs 2 more in a row"…)
  @spec status_text(:ready | {atom(), pos_integer()}) :: String.t()
  def status_text(:ready), do: gettext("Ready")

  def status_text({:runs, n}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Needs 1 more run}}\n* {{Needs {$count} more runs}}",
        count: n
      )

  def status_text({:days, n}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Needs runs on 1 more day}}\n* {{Needs runs on {$count} more days}}",
        count: n
      )

  def status_text({:in_a_row, n}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Needs 1 more good run in a row}}\n* {{Needs {$count} more good runs in a row}}",
        count: n
      )

  def status_text({:failed, n}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 run failed recently}}\n* {{{$count} runs failed recently}}",
        count: n
      )

  def status_text({:checks, n}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Needs 1 more check}}\n* {{Needs {$count} more checks}}",
        count: n
      )

  @doc ~s(When a request expires unanswered, in the site's time zone: "Expires Jan 4, 14:05", or nil.)
  @spec expires_text(t()) :: String.t() | nil
  def expires_text(%{expires_at: %DateTime{} = at, site_id: site_id}),
    do: gettext("Expires {$day}", day: MishkaAutomationWeb.Trust.When.text(at, site_id))

  def expires_text(_request), do: nil

  @doc ~s(The move of a request: "Level 2 → 3".)
  @spec move_text(map()) :: String.t()
  def move_text(%{from: from, to: to}), do: gettext("Level {$from} → {$to}", from: from, to: to)

  @doc """
  One measured number with its unit and what the rule needs, which reads right also past the
  target: "24 runs (needs 30)", "12 days (needs 3)", "18 in a row (needs 20)".
  """
  @spec of_text(%{have: non_neg_integer(), need: pos_integer()}, :runs | :days | :in_a_row) ::
          String.t()
  def of_text(%{have: have, need: need}, unit),
    do: gettext("{$have} (needs {$need})", have: amount(have, unit), need: need)

  defp amount(n, :runs),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 run}}\n* {{{$count} runs}}",
        count: n
      )

  defp amount(n, :days),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 day}}\n* {{{$count} days}}",
        count: n
      )

  defp amount(n, :in_a_row), do: gettext("{$count} in a row", count: n)

  @doc ~s{The checks recorded against those needed: "3 done (needs 5)", or "None needed".}
  @spec checks_text(map()) :: String.t()
  def checks_text(%{checks: []}), do: gettext("None needed")

  def checks_text(%{checks: checks, checks_done: done}),
    do: gettext("{$have} done (needs {$need})", have: done, need: length(checks))
end
