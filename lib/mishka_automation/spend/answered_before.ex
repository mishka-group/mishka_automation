# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.AnsweredBefore do
  @moduledoc """
  The SQL of the `custom_statements :fill_answered_by` entry of `MishkaAutomation.AssistantMessage`: the
  answers of the assistant from before an answer kept which model wrote it
  (`MishkaAutomation.Spend.AnsweredBy`) get that once, with the migration that adds the two columns.

  It reads the rows as they are in the database it runs on, a column that is not there yet as unknown, so it
  stands beside the other changes of the same migration.
  """

  @messages "mishka_automation_assistant_messages"
  @runs "mishka_automation_runs"
  @turns "mishka_automation_agent_turns"
  @models "mishka_automation_models"
  @providers "mishka_automation_model_providers"
  # The one step of an assistant's run (`MishkaAutomation.Resources.Actions.EndAnswer.step_id/0`).
  @step "assistant"

  @doc """
  The statement that gives every answer that ended before its facts were kept its end, from its run, and
  its facts, from that run's turns. What is gone stays unknown. It changes nothing a second time, and a
  database that has no runs yet is left as it is.
  """
  @spec up() :: String.t()
  def up do
    """
    DO $$ BEGIN
      IF to_regclass('#{@runs}') IS NULL OR to_regclass('#{@turns}') IS NULL
         OR to_regclass('#{@models}') IS NULL OR to_regclass('#{@providers}') IS NULL THEN
        RETURN;
      END IF;

      UPDATE #{@messages} AS m
      SET ended_at = r.finished_at, answered_by = COALESCE(found.facts, m.answered_by)
      FROM #{@runs} AS r
      LEFT JOIN LATERAL (
        WITH turns AS (
          SELECT to_jsonb(a) AS t FROM #{@turns} AS a
          WHERE a.run_id = r.id AND a.step_id = '#{@step}' AND a.model IS NOT NULL
        ), asked AS (
          SELECT t->>'model' AS id, t->>'provider' AS provider, MAX((t->>'turn')::int) AS last
          FROM turns GROUP BY 1, 2
        )
        SELECT jsonb_build_object(
          'models', (
            SELECT jsonb_agg(
              jsonb_strip_nulls(jsonb_build_object('id', asked.id, 'provider', asked.provider, 'name', (
                SELECT model.name FROM #{@models} AS model
                JOIN #{@providers} AS provider ON provider.id = model.provider_id
                WHERE model.site_id = r.site_id AND model.model_id = asked.id AND provider.slug = asked.provider
                LIMIT 1
              ))) ORDER BY asked.last)
            FROM asked
          ),
          'tokens_in', SUM(COALESCE((t->>'tokens_in')::bigint, 0) + COALESCE((t->>'cache_read')::bigint, 0) + COALESCE((t->>'cache_write')::bigint, 0)),
          'tokens_out', SUM(COALESCE((t->>'tokens_out')::bigint, 0)),
          'calls', COUNT(*),
          'tools', SUM(CASE jsonb_typeof(t->'calls') WHEN 'array' THEN jsonb_array_length(t->'calls') ELSE 0 END),
          'unpriced', COUNT(*) FILTER (WHERE t->>'cost_from' IN ('none', 'partial')),
          'ms', SUM(GREATEST(COALESCE((t->>'ran_ms')::bigint, 0), COALESCE((t->>'model_ms')::bigint, 0)))
        ) AS facts
        FROM turns HAVING COUNT(*) > 0
      ) AS found ON TRUE
      WHERE m.run_id = r.id AND m.site_id = r.site_id AND m.role = 'assistant'
        AND m.state <> 'working' AND m.ended_at IS NULL;
    END $$;
    """
  end
end
