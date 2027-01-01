# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.Evidence do
  @moduledoc """
  A workflow's `evidence`: what its gate measures since its last level change, in one grouped read
  (`MishkaAutomation.Resources.Fragments.WorkflowTrust`).

  `clean`, the row that earns a workflow more freedom, counts only runs that really went well: a
  failed run breaks it, and so does one that finished with a warning (`warned` on
  `MishkaAutomation.Run`). `bad_number`, `bad_state` (`"failed"` or `"warned"`) and `bad_at` are the
  newest run that broke it.

  `failed_week` counts the failed runs of the last N days, N being the site's "No failed run in
  the last" setting of the Autonomy levels plugin (`MishkaAutomation.Workflow.Trust.rule/1`,
  `days`). The site is the read's tenant, so every caller that reads one site's workflows gets that
  site's window with no argument to pass; a read with no tenant (a master across sites) gets
  All sites' value. `days` are the days of the site's clock, by its difference to UTC now.
  """

  use Ash.Resource.Calculation

  import Ash.Expr

  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Workflow.Trust

  @impl true
  def load(_query, _opts, _context), do: [:level_since]

  @impl true
  def expression(_opts, context) do
    site_id = Map.get(context, :tenant)
    days = site_id |> Trust.rule() |> Map.fetch!(:days)
    ahead = SiteClock.ahead(site_id)

    expr(
      fragment(
        """
        (SELECT jsonb_build_object(
           'runs', count(r.id),
           'clean', count(r.id) FILTER (WHERE r.state = 'succeeded' AND NOT r.warned
                                             AND r.inserted_at > l.bad_at),
           'days', count(DISTINCT (r.inserted_at + interval '1 second' * ?)::date),
           'people', count(DISTINCT r.started_by_id),
           'sources', count(DISTINCT r.started_by_kind),
           'failed_week', (SELECT count(*) FROM mishka_automation_runs AS f
                           WHERE f.workflow_id = ? AND NOT f.sandbox AND f.state = 'failed'
                             AND f.inserted_at >= (now() AT TIME ZONE 'UTC') - interval '1 day' * ?),
           'approved', max(c.approved), 'changes', max(c.changes),
           'rejected', max(c.rejected), 'streak', max(c.streak),
           'bad_number', max(l.bad_number), 'bad_state', max(l.bad_state),
           'bad_at', max(l.bad_when))
         FROM (SELECT s.since, COALESCE(bad.inserted_at, '-infinity'::timestamp) AS bad_at,
                      bad.number AS bad_number, bad.inserted_at AS bad_when,
                      CASE WHEN bad.state = 'succeeded' THEN 'warned' ELSE bad.state::text END AS bad_state
               FROM (SELECT COALESCE(?, '-infinity'::timestamp) AS since) AS s
               LEFT JOIN LATERAL (SELECT b.inserted_at, b.number, b.state FROM mishka_automation_runs AS b
                                  WHERE b.workflow_id = ? AND NOT b.sandbox
                                    AND (b.state = 'failed' OR (b.state = 'succeeded' AND b.warned))
                                    AND b.inserted_at >= s.since
                                  ORDER BY b.inserted_at DESC LIMIT 1) AS bad ON true) AS l
         CROSS JOIN (SELECT
             count(*) FILTER (WHERE w.answer_kind = 'approved') AS approved,
             count(*) FILTER (WHERE w.answer_kind = 'changes') AS changes,
             count(*) FILTER (WHERE w.answer_kind = 'rejected') AS rejected,
             count(*) FILTER (WHERE w.answer_kind = 'approved' AND w.answered_at > COALESCE(
               (SELECT max(w2.answered_at) FROM mishka_automation_waits AS w2
                JOIN mishka_automation_runs AS r2 ON r2.id = w2.run_id
                WHERE r2.workflow_id = ? AND NOT r2.sandbox AND r2.inserted_at >= (now() AT TIME ZONE 'UTC') - interval '30 days'
                  AND w2.kind = 'decision' AND w2.answer_kind IN ('changes', 'rejected')
                  AND w2.answered_at >= (now() AT TIME ZONE 'UTC') - interval '30 days'),
               '-infinity'::timestamp)) AS streak
           FROM mishka_automation_waits AS w
           JOIN mishka_automation_runs AS rw ON rw.id = w.run_id
           WHERE rw.workflow_id = ? AND NOT rw.sandbox AND rw.inserted_at >= (now() AT TIME ZONE 'UTC') - interval '30 days'
             AND w.kind = 'decision' AND w.state = 'answered'
             AND w.answered_at >= (now() AT TIME ZONE 'UTC') - interval '30 days') AS c
         LEFT JOIN mishka_automation_runs AS r
           ON r.workflow_id = ? AND NOT r.sandbox AND r.inserted_at >= l.since
              AND r.state IN ('succeeded', 'failed'))
        """,
        ^ahead,
        ^ref(:id),
        ^days,
        ^ref(:level_since),
        ^ref(:id),
        ^ref(:id),
        ^ref(:id),
        ^ref(:id)
      )
    )
  end
end
