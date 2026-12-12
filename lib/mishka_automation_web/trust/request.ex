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

    * what we measured, each with its target under the site's rule
      (`MishkaAutomation.Workflow.Trust.rule/1`): `runs` ("24 of 30"), `in_a_row` ("18 of 20") and
      `failed` (failed runs in the last 7 days, none allowed);
    * the checklist: only the person lines this move needs (`MishkaAutomation.Trust.Checklist.required/2`),
      each recorded or not, with what was recorded;
    * its `status`: `:ready`, or the first thing it still needs, in the order the engine checks
      them (`{:runs, n}`, `{:in_a_row, n}`, `{:failed, n}`, `{:checks, n}`).

  A request is `ready?` when every measured line holds and every needed check is recorded, which
  is what the answer asks before it raises (`MishkaAutomation.Resources.Changes.LevelAnswered`).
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
          runs: %{have: non_neg_integer(), need: pos_integer()},
          in_a_row: %{have: non_neg_integer(), need: pos_integer()},
          failed: non_neg_integer(),
          checks: [map()],
          checks_done: non_neg_integer(),
          until: DateTime.t() | nil,
          status: :ready | {atom(), pos_integer()},
          ready?: boolean()
        }

  @doc "What the level card `card` (its `decision` and `workflow` loaded) says, see the moduledoc."
  @spec summary(map()) :: t()
  def summary(card) do
    decision = card.decision || %{}
    workflow = Map.get(card, :workflow)
    rule = Trust.rule(card.site_id)
    numbers = Trust.numbers(workflow && workflow.evidence)
    recorded = decision["evidence"] || %{}
    from = decision["from"] || (workflow && workflow.level) || 1
    to = decision["to"] || from + 1
    checks = checks(Checklist.required(rule, to), recorded)
    done = Enum.count(checks, & &1.done?)

    status = status(numbers, rule, length(checks) - done)

    %{
      id: card.id,
      workflow_id: Map.get(card, :workflow_id),
      site_id: card.site_id,
      site: Helpers.site_name(card),
      name: name(workflow, decision),
      from: from,
      to: to,
      asked_by: decision["asked_by"] || gettext("Someone"),
      asked_at: Map.get(card, :inserted_at),
      reason: decision["prompt"],
      numbers: numbers,
      rule: rule,
      runs: %{have: numbers.runs, need: rule.runs},
      in_a_row: %{have: numbers.clean, need: rule.in_a_row},
      failed: numbers.failed_week,
      checks: checks,
      checks_done: done,
      until: Trust.until(recorded),
      status: status,
      ready?: status == :ready
    }
  end

  defp name(%{name: name}, _decision) when is_binary(name), do: name
  defp name(_workflow, %{"workflow_name" => name}) when is_binary(name), do: name
  defp name(_workflow, _decision), do: gettext("A workflow")

  defp checks(lines, recorded) do
    for line <- lines do
      entry = recorded[line]

      %{
        key: line,
        name: Checklist.name(line),
        done?: match?(%{"text" => text} when text != "", entry),
        entry: entry
      }
    end
  end

  defp status(%{runs: runs}, %{runs: need}, _missing) when runs < need, do: {:runs, need - runs}

  defp status(%{clean: clean}, %{in_a_row: need}, _missing) when clean < need,
    do: {:in_a_row, need - clean}

  defp status(%{failed_week: failed}, _rule, _missing) when failed > 0, do: {:failed, failed}
  defp status(_numbers, _rule, missing) when missing > 0, do: {:checks, missing}
  defp status(_numbers, _rule, _missing), do: :ready

  @doc ~s(The badge of a status: "Ready", "Needs 6 more runs", "Needs 2 more in a row"…)
  @spec status_text(:ready | {atom(), pos_integer()}) :: String.t()
  def status_text(:ready), do: gettext("Ready")

  def status_text({:runs, n}),
    do: ngettext("Needs 1 more run", "Needs %{count} more runs", n)

  def status_text({:in_a_row, n}),
    do: ngettext("Needs 1 more good run in a row", "Needs %{count} more good runs in a row", n)

  def status_text({:failed, n}),
    do: ngettext("1 run failed this week", "%{count} runs failed this week", n)

  def status_text({:checks, n}),
    do: ngettext("Needs 1 more check", "Needs %{count} more checks", n)

  @doc ~s(The move of a request: "Level 2 → 3".)
  @spec move_text(map()) :: String.t()
  def move_text(%{from: from, to: to}), do: gettext("Level %{from} → %{to}", from: from, to: to)

  @doc ~s(One measured number against its target: "24 of 30".)
  @spec of_text(%{have: non_neg_integer(), need: pos_integer()}) :: String.t()
  def of_text(%{have: have, need: need}),
    do: gettext("%{have} of %{need}", have: have, need: need)

  @doc ~s(The checks recorded against those needed: "3 of 5", or "None needed".)
  @spec checks_text(map()) :: String.t()
  def checks_text(%{checks: []}), do: gettext("None needed")

  def checks_text(%{checks: checks, checks_done: done}),
    do: gettext("%{have} of %{need}", have: done, need: length(checks))
end
