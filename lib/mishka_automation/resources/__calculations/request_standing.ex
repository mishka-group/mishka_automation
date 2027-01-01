# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.RequestStanding do
  @moduledoc """
  Where an open request to go up stands (`standing` of `MishkaAutomation.Wait`), told by the
  database so the Trust page counts its Requests and keeps them to one group without reading them:
  the group `MishkaAutomation.Trust.Checklist.group/1` names for
  `MishkaAutomation.Trust.Checklist.standing/4`, as a word:

    * `"runs"`: its workflow's `evidence` holds too few runs, days or runs in a row for the rule,
      or a run that failed in the site's window;
    * `"checks"`: only person lines its move needs are not on record (an end date that has passed
      is not);
    * `"ready"`: nothing is missing.

  `rules` holds the rule of each site by its id (`MishkaAutomation.Trust.Checklist.rules/1`); the numbers of
  the workflow's own rule win over them, as in `MishkaAutomation.Workflow.Trust.rule_of/1`.
  """

  use Ash.Resource.Calculation

  import Ash.Expr

  @impl true
  def expression(_opts, _context) do
    expr(
      fragment(
        """
        (SELECT CASE
           WHEN COALESCE((x.seen ->> 'runs')::int, 0) < (x.rule ->> 'runs')::int
             OR COALESCE((x.seen ->> 'days')::int, 0) < (x.rule ->> 'spread_days')::int
             OR COALESCE((x.seen ->> 'clean')::int, 0) < (x.rule ->> 'in_a_row')::int
             OR COALESCE((x.seen ->> 'failed_week')::int, 0) > 0 THEN 'runs'
           WHEN EXISTS (
             SELECT 1 FROM jsonb_array_elements_text(x.rule -> 'checks' -> x.goes_to) AS needed(line)
             WHERE CASE
               WHEN line <> 'expiry' THEN COALESCE(x.recorded #>> ARRAY[line, 'text'], '') = ''
               WHEN x.recorded #>> '{expiry,until}' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T'
                 THEN (x.recorded #>> '{expiry,until}')::timestamptz <= now()
               ELSE true
             END) THEN 'checks'
           ELSE 'ready'
         END
         FROM (SELECT ?::jsonb AS seen, ? -> 'evidence' AS recorded, (?::jsonb -> (?)::text) || COALESCE(?, '{}'::jsonb) AS rule,
                      COALESCE(? ->> 'to', (? + 1)::text) AS goes_to
               OFFSET 0) AS x)
        """,
        workflow.evidence,
        decision,
        ^arg(:rules),
        site_id,
        workflow.trust_rule,
        decision,
        workflow.level
      )
    )
  end
end
